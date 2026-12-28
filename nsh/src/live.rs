use crate::{
    machines::{SavedMachine, Token},
    session::Open,
};
use nsh_core::{platform::Lifecycle, prelude::*};
use rho_mobile_core::{
    BridgeRefusal, Client, ClientError, ClientEvent, ConnectionFailure, ConnectionState, Focus,
    Machine, MachineBotEntry, SessionListing,
};
use std::sync::Arc;

#[derive(Clone, PartialEq)]
pub(crate) struct LiveMachine {
    pub saved: SavedMachine,
    pub state: ConnectionState,
}

#[derive(Clone, Copy)]
pub(crate) struct Live {
    pub client: Signal<Arc<Client>>,
    machines: Signal<Vec<LiveMachine>>,
    pub sessions: Signal<SessionListing>,
    pub bots: Signal<Vec<MachineBotEntry>>,
    pub open: Signal<Option<Open>>,
}

impl Live {
    pub(crate) fn start(saved: Vec<(SavedMachine, Token)>) -> Self {
        let client = Arc::new(Client::new());
        let live = Self {
            client: signal_with(client.clone(), SignalEquals::Never),
            machines: signal(Vec::new()),
            sessions: signal(SessionListing::default()),
            bots: signal(Vec::new()),
            open: signal(None),
        };
        for (machine, token) in saved {
            match token {
                Token::Kept(value) => live.add(machine, value),
                Token::Refused(reason) => live.set(
                    machine,
                    ConnectionState::Failed {
                        failure: ConnectionFailure::Refused(reason),
                    },
                ),
            }
        }
        spawn(async move {
            loop {
                live.event(client.next_event().await);
            }
        });
        let away = stored(false);
        effect(move || {
            let state = lifecycle();
            let client = live.client.get();
            client.set_focus(if state == Lifecycle::Active {
                Focus::Focused
            } else {
                Focus::Unfocused
            });
            away.with(|away| match state {
                Lifecycle::Background if !*away => {
                    *away = true;
                    client.begin_suspend();
                    #[cfg(target_os = "ios")]
                    let hold = background::hold(client.clone());
                    spawn(async move {
                        client.suspend().await;
                        #[cfg(target_os = "ios")]
                        background::finish(hold);
                    });
                }
                Lifecycle::Active if *away => {
                    *away = false;
                    client.resume_now();
                }
                _ => (),
            });
        });
        live
    }
    pub(crate) fn machines(self) -> Signal<Vec<LiveMachine>> {
        self.machines
    }
    pub(crate) fn add(self, machine: SavedMachine, token: String) {
        let state = match self.client.get().connect(&Machine {
            id: machine.id.clone(),
            address: machine.address.clone(),
            token,
        }) {
            Ok(()) => ConnectionState::Connecting,
            Err(ClientError::InvalidToken) => ConnectionState::Failed {
                failure: ConnectionFailure::Refused(BridgeRefusal::Token),
            },
            Err(_) => ConnectionState::Failed {
                failure: ConnectionFailure::Failed("Invalid address".into()),
            },
        };
        self.set(machine, state);
    }
    fn set(self, saved: SavedMachine, state: ConnectionState) {
        self.machines.update(|rows| {
            rows.retain(|row| row.saved.id != saved.id);
            rows.push(LiveMachine { saved, state });
        });
    }
    fn event(self, event: ClientEvent) {
        use ClientEvent::*;
        match event {
            Connection {
                machine,
                pairing,
                state,
            } if self.client.get().machine_pairing(&machine) == Some(pairing) => {
                self.machines.update(|rows| {
                    if let Some(row) = rows.iter_mut().find(|row| row.saved.id == machine) {
                        row.state = state;
                    }
                })
            }
            MachineRemoved { machine } if self.client.get().machine_pairing(&machine).is_none() => {
                self.machines
                    .update(|rows| rows.retain(|row| row.saved.id != machine))
            }
            SessionsChanged { list } => self.sessions.set(list),
            BotsChanged { bots } => self.bots.set(bots),
            TimelineReplaced {
                ref machine,
                ref session,
                ..
            }
            | TimelineChanged {
                ref machine,
                ref session,
                ..
            }
            | TimelinePrepended {
                ref machine,
                ref session,
                ..
            }
            | TurnChanged {
                ref machine,
                ref session,
                ..
            }
            | ComposingChanged {
                ref machine,
                ref session,
                ..
            }
            | InputAsked {
                ref machine,
                ref session,
                ..
            }
            | InputResolved {
                ref machine,
                ref session,
                ..
            }
            | SessionDetached {
                ref machine,
                ref session,
                ..
            } => {
                if let Some(open) = self.open.get()
                    && open.matches(machine, session)
                {
                    open.apply(event);
                }
            }
            _ => (),
        }
    }
}

#[cfg(target_os = "ios")]
mod background {
    use block2::RcBlock;
    use dispatch2::DispatchQueue;
    use objc2::MainThreadMarker;
    use objc2_ui_kit::UIApplication;
    use rho_mobile_core::Client;
    use std::sync::{Arc, Mutex};

    type Hold = Arc<Mutex<Option<usize>>>;
    pub(super) fn hold(client: Arc<Client>) -> Hold {
        let task = Hold::default();
        let started = task.clone();
        DispatchQueue::main().exec_async(move || {
            let app = UIApplication::sharedApplication(MainThreadMarker::new().unwrap());
            let expire = RcBlock::new({
                let task = started.clone();
                move || {
                    if let Some(id) = task.lock().unwrap().take() {
                        client.suspend_now();
                        UIApplication::sharedApplication(MainThreadMarker::new().unwrap())
                            .endBackgroundTask(id);
                    }
                }
            });
            let id = app.beginBackgroundTaskWithExpirationHandler(Some(&expire));
            *started.lock().unwrap() = Some(id);
        });
        task
    }
    pub(super) fn finish(task: Hold) {
        DispatchQueue::main().exec_async(move || {
            if let Some(id) = task.lock().unwrap().take() {
                UIApplication::sharedApplication(MainThreadMarker::new().unwrap())
                    .endBackgroundTask(id);
            }
        });
    }
}
