//! One machine's connection over its life: dial, follow, and dial again.
//!
//! The phone's life is simpler than the desktop's: the app closes every
//! socket when it goes to the background ([`crate::Client::suspend`]) and
//! dials again when it comes back ([`crate::Client::resume_now`]). In
//! between, a connection that drops, or stalls on its heartbeat, is cut
//! and dialed again, as each try ends; nothing keeps a stalled link alive
//! beside a fresh one. A connection that gets through attaches the open
//! sessions again, each from its cursor, before it reads the job list.
//!
//! ```text
//! Connecting ──ok──▶ Connected ──drop──▶ Reconnecting ──ok──▶ Connected
//!     │                  │stall                │
//!     │refused/15 s      ▼                     │refused
//!     ▼              Stalled ──▶ Reconnecting  ▼
//!  Refused ◀───────────────────────────── Refused
//! ```

use std::{sync::Arc, time::Duration};

use rho_ui_core::{Daemon, DaemonError, DaemonEvent, DaemonEvents, DaemonTarget};
use tokio::{sync::mpsc, time::Instant};

use crate::{
    client::{Inner, MachineLink},
    event::{ConnectionState, Refusal},
};

/// How often a machine is tried again while the network fails its tries
/// ([`DaemonError::Offline`]), counted from when each began: a try that
/// fails at once (no route, no name) waits out the rest; one that dials
/// until its own deadline is followed at once.
///
/// TODO: rho-ui's `REDIAL_WAIT` (`crates/rho-ui/src/app/link.rs`), the
/// same decision. Use it from rho-ui-core once it moves there.
pub(crate) const REDIAL_WAIT: Duration = Duration::from_secs(1);

/// How long a first connect, or one the app asked for on resuming, keeps
/// dialing a machine the network can't reach before it says so. A redial
/// after a connection dropped keeps on until it gets through.
///
/// TODO: the bridge's own connect deadline in rho-ui-core is 15 s
/// (`CONNECT_TIMEOUT`, private). Use one rho-ui-core exports once it does.
pub(crate) const FIRST_CONNECT_DEADLINE: Duration = Duration::from_secs(15);

/// How a machine is dialed: [`REDIAL_WAIT`] and [`FIRST_CONNECT_DEADLINE`],
/// which a test may shorten (`Client::set_timing`).
#[derive(Clone, Copy, Debug)]
pub(crate) struct Timing {
    pub(crate) redial_wait: Duration,
    pub(crate) first_connect: Duration,
}

impl Default for Timing {
    fn default() -> Self {
        Self {
            redial_wait: REDIAL_WAIT,
            first_connect: FIRST_CONNECT_DEADLINE,
        }
    }
}

/// What the app asks of a machine's connection.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Command {
    /// Dial again now, cutting any connection there is.
    ResumeNow,
    /// Close the connection, and dial nothing until [`Self::ResumeNow`].
    Suspend,
}

/// Why a connection ended.
enum Ended {
    /// It dropped, or was cut after it stalled: dial again.
    Dropped,
    /// The app asked to dial again now.
    Resume,
    /// The app went to the background.
    Suspend,
    /// The machine was removed, or the client dropped.
    Gone,
}

/// Runs `machine`'s connection until the machine is removed.
pub(crate) async fn drive(
    inner: Arc<Inner>,
    machine: Arc<MachineLink>,
    mut commands: mpsc::UnboundedReceiver<Command>,
) {
    let mut first = true;
    loop {
        let state = if first {
            ConnectionState::Connecting
        } else {
            ConnectionState::Reconnecting
        };
        machine.set_state(&inner, state);
        let timing = *inner
            .timing
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let deadline = first.then(|| Instant::now() + timing.first_connect);
        let dialed = tokio::select! {
            dialed = dial(&machine.target, timing.redial_wait, deadline) => dialed,
            command = commands.recv() => match command {
                None => return,
                Some(Command::ResumeNow) => {
                    first = true;
                    continue;
                }
                Some(Command::Suspend) => {
                    if !suspended(&inner, &machine, &mut commands).await {
                        return;
                    }
                    first = true;
                    continue;
                }
            },
        };
        let ended = match dialed {
            Ok((daemon, events)) => run(&inner, &machine, daemon, events, &mut commands).await,
            Err(error) => {
                let state = ConnectionState::Refused {
                    reason: Refusal::of(&error),
                    message: error.to_string(),
                };
                machine.set_state(&inner, state);
                match commands.recv().await {
                    None => Ended::Gone,
                    Some(Command::ResumeNow) => Ended::Resume,
                    Some(Command::Suspend) => Ended::Suspend,
                }
            }
        };
        first = match ended {
            Ended::Dropped => false,
            Ended::Resume => true,
            Ended::Suspend => {
                if !suspended(&inner, &machine, &mut commands).await {
                    return;
                }
                true
            }
            Ended::Gone => return,
        };
    }
}

/// Waits, suspended, for the app to resume; `false` once the machine is
/// gone.
async fn suspended(
    inner: &Inner,
    machine: &MachineLink,
    commands: &mut mpsc::UnboundedReceiver<Command>,
) -> bool {
    machine.set_state(inner, ConnectionState::Suspended);
    loop {
        match commands.recv().await {
            None => return false,
            Some(Command::ResumeNow) => return true,
            Some(Command::Suspend) => {}
        }
    }
}

/// Connects to `target`, trying again as each try ends, at most every
/// `wait`, while the network fails it, until `deadline`, if any. Any other
/// failure ends it.
async fn dial(
    target: &DaemonTarget,
    wait: Duration,
    deadline: Option<Instant>,
) -> Result<(Daemon, DaemonEvents), DaemonError> {
    let mut last = None;
    let tries = async {
        loop {
            // Counts from now, while the try runs.
            let pause = tokio::time::sleep(wait);
            match Daemon::connect_running(target.clone()).await {
                Err(error @ DaemonError::Offline(_)) => {
                    last = Some(error);
                    pause.await;
                }
                done => return done,
            }
        }
    };
    let Some(deadline) = deadline else {
        return tries.await;
    };
    match tokio::time::timeout_at(deadline, tries).await {
        Ok(done) => done,
        Err(_) => Err(last.unwrap_or_else(|| {
            DaemonError::Offline("the machine didn't answer in time".to_owned())
        })),
    }
}

/// Follows a connection until it ends: attaches the open sessions again
/// and reads the session list, while routing the daemon's events.
async fn run(
    inner: &Arc<Inner>,
    machine: &Arc<MachineLink>,
    daemon: Daemon,
    mut events: DaemonEvents,
    commands: &mut mpsc::UnboundedReceiver<Command>,
) -> Ended {
    let open = machine.connected(daemon.clone());
    machine.set_state(inner, ConnectionState::Connected);
    let sync = inner.spawn(MachineLink::resync(
        Arc::clone(inner),
        Arc::clone(machine),
        daemon.clone(),
        open,
    ));
    let ended = loop {
        tokio::select! {
            event = events.recv() => match event {
                None => break Ended::Dropped,
                Some(DaemonEvent::Stalled { .. }) => {
                    // Cut: its events end, and a fresh connection follows.
                    machine.set_state(inner, ConnectionState::Stalled);
                    daemon.close();
                }
                Some(event) => machine.route(inner, &daemon, event),
            },
            command = commands.recv() => {
                daemon.close();
                break match command {
                    None => Ended::Gone,
                    Some(Command::ResumeNow) => Ended::Resume,
                    Some(Command::Suspend) => Ended::Suspend,
                };
            }
        }
    };
    sync.abort();
    machine.disconnected();
    ended
}

#[cfg(test)]
mod tests {
    use rho_ui_core::{BridgeAddress, BridgeTarget};

    use super::*;

    /// A first connect to a machine that never answers gives up at
    /// [`FIRST_CONNECT_DEADLINE`], on the client's clock, which a paused
    /// runtime moves at once: the tries themselves run on rho-ui-core's
    /// I/O runtime, in real time.
    #[tokio::test(start_paused = true)]
    async fn a_first_connect_gives_up_after_its_deadline() {
        let closed = std::net::TcpListener::bind("127.0.0.1:0").expect("a port");
        let port = closed.local_addr().expect("an address").port();
        drop(closed);
        let token = format!("rho_daemon_{}", "0a".repeat(32));
        let target = DaemonTarget::Bridge(BridgeTarget::with_token(
            BridgeAddress::parse(&format!("ws://127.0.0.1:{port}/ws")).expect("an address"),
            token.parse().expect("a token"),
        ));
        let started = Instant::now();
        let dialed = dial(&target, REDIAL_WAIT, Some(started + FIRST_CONNECT_DEADLINE)).await;
        assert!(
            matches!(dialed, Err(DaemonError::Offline(_))),
            "{:?}",
            dialed.map(|(daemon, _)| daemon)
        );
        assert_eq!(started.elapsed(), FIRST_CONNECT_DEADLINE);
    }
}
