//! The open session: `rho-mobile-core`'s client, and its timeline as a
//! signal. The spike's machine is the core's fake one, replaying a session
//! recorded from a real daemon, which the client reaches over a socket as it
//! would a paired machine.

use std::rc::Rc;

use nsh_core::prelude::*;
use rho_mobile_core::{
    Client, ClientEvent, ConnectionState, FakeMachine, PromptKey, SessionTimeline, TurnState,
};

const RECORDING: &str = include_str!("../fixtures/recorded-session.jsonl");
const MACHINE: &str = "local";
const SESSION: &str = "2ada26de-934c-4e53-9639-2fa67a92e3b9";
/// The recorded session's title.
pub(crate) const TITLE: &str = "Sort tally ties alphabetically and add test";

/// The session on screen.
#[derive(Clone, Copy)]
pub(crate) struct Open {
    pub(crate) timeline: Signal<Option<SessionTimeline>>,
    client: StoredClient,
}

type StoredClient = Signal<Shared>;

/// The client, equal only to itself.
#[derive(Clone)]
struct Shared(Rc<Client>);

impl PartialEq for Shared {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}

/// Connects to the machine and follows the session for as long as the
/// component lives.
pub(crate) fn open() -> Open {
    let timeline = signal(None);
    let client = Rc::new(Client::new());
    let machine = FakeMachine::start_replaying(RECORDING);
    client
        .connect(&machine.machine(MACHINE.to_owned()))
        .expect("the fake machine's address and token are well formed");
    let shared = signal(Shared(Rc::clone(&client)));
    spawn(async move {
        let _machine = machine;
        loop {
            match client.next_event().await {
                ClientEvent::Connection {
                    state: ConnectionState::Connected,
                    ..
                } => {
                    let client = Rc::clone(&client);
                    spawn(async move {
                        if let Err(error) = client.attach(MACHINE, SESSION).await {
                            log::error!("attach failed: {error}");
                        }
                    });
                }
                event => apply(timeline, event),
            }
        }
    });
    Open {
        timeline,
        client: shared,
    }
}

/// Folds what the client says into the timeline.
fn apply(shown: Signal<Option<SessionTimeline>>, event: ClientEvent) {
    match event {
        ClientEvent::TimelineReplaced { timeline, .. } => shown.set(Some(timeline)),
        ClientEvent::TimelineChanged { change, .. } => shown.update(|timeline| {
            let Some(timeline) = timeline else { return };
            timeline.rows.truncate(change.rows_from as usize);
            timeline.rows.extend(change.rows);
            timeline.turns.truncate(change.turns_from as usize);
            timeline.turns.extend(change.turns);
        }),
        ClientEvent::TurnChanged { state, .. } => shown.update(|timeline| {
            if let Some(timeline) = timeline {
                timeline.state = state;
            }
        }),
        _ => {}
    }
}

impl Open {
    /// Whether a turn runs, so a message steers it.
    pub(crate) fn running(self) -> bool {
        self.timeline.with(|timeline| {
            timeline.as_ref().is_some_and(|timeline| {
                matches!(
                    timeline.state,
                    TurnState::Running { .. } | TurnState::NeedsYou { .. }
                )
            })
        })
    }

    /// Sends `text`: a prompt, or a steer while a turn runs.
    pub(crate) fn send(self, text: String) {
        let client = self.client.get().0;
        let running = self.running();
        spawn(async move {
            let sent = if running {
                client.steer(MACHINE, SESSION, &text, Vec::new()).await
            } else {
                let key = PromptKey::new();
                client
                    .prompt(MACHINE, SESSION, &text, Vec::new(), &key)
                    .await
            };
            if let Err(error) = sent {
                log::error!("the message was not sent: {error}");
            }
        });
    }
}
