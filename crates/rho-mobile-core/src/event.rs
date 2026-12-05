//! What the [`crate::Client`] tells the app, one event at a time
//! ([`crate::Client::next_event`]), and its errors.

use rho_ui_core::{BridgeRefusal, DaemonError};

use crate::{
    session_list::SessionRow,
    snapshot::{InputPrompt, Transcript, TranscriptEntry, TurnState},
};

/// Something that changed, for the app to show.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ClientEvent {
    /// A machine's connection moved to `state`.
    Connection {
        /// The machine, as [`crate::Machine::id`] named it.
        machine: String,
        /// Where its connection is now.
        state: ConnectionState,
    },
    /// The session list changed: every machine's rows, ranked
    /// ([`crate::session_list::rank`]).
    SessionsChanged {
        /// All of them, in order.
        rows: Vec<SessionRow>,
    },
    /// An attached session's whole transcript, after a reconnect attached it
    /// again, or after the daemon rewrote what it had shown, as when a
    /// provider's response was discarded.
    TranscriptReplaced {
        /// The machine.
        machine: String,
        /// The session.
        session: String,
        /// What the daemon sent again.
        resume: Resume,
        /// The transcript as it stands.
        transcript: Transcript,
    },
    /// One entry of an attached session's transcript was added or changed.
    EntryChanged {
        /// The machine.
        machine: String,
        /// The session.
        session: String,
        /// Its index in the transcript; one past the last adds it.
        index: u64,
        /// The entry as it stands.
        entry: TranscriptEntry,
    },
    /// An attached session's turn started, ended, or waits for a person.
    TurnChanged {
        /// The machine.
        machine: String,
        /// The session.
        session: String,
        /// Its state now.
        state: TurnState,
    },
    /// An attached session's turn asks a person something.
    InputAsked {
        /// The machine.
        machine: String,
        /// The session.
        session: String,
        /// What it asks.
        input: InputPrompt,
    },
    /// A request closed: answered here or elsewhere, or withdrawn.
    InputResolved {
        /// The machine.
        machine: String,
        /// The session.
        session: String,
        /// The request, as [`InputPrompt::id`] named it.
        input: u64,
    },
}

/// Where a machine's connection is.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ConnectionState {
    /// Dialing it for the first time, or again after it refused or the
    /// app resumed it.
    Connecting,
    /// Connected: its sessions and their events follow.
    Connected,
    /// Nothing came over the connection for a while: it is cut, and
    /// [`Self::Reconnecting`] follows.
    Stalled,
    /// Dialing it again after the connection dropped, as each try ends.
    Reconnecting,
    /// The app went to the background ([`crate::Client::suspend`]): the
    /// connection is closed until [`crate::Client::resume_now`].
    Suspended,
    /// It refused, or didn't answer in time: nothing dials it again until
    /// [`crate::Client::resume_now`].
    Refused {
        /// What the user fixes.
        reason: Refusal,
        /// Why, for people.
        message: String,
    },
}

/// Why a machine refused, or wasn't reached.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Refusal {
    /// The bridge doesn't know the token, or it was revoked.
    Token,
    /// The bridge doesn't allow the address's host name.
    Host,
    /// `ws://` would carry the token where it may be read: it needs `wss://`.
    NeedsTls,
    /// The daemon speaks another protocol version.
    Incompatible,
    /// It didn't answer: the network failed every try.
    Unreachable,
    /// Anything else.
    Other,
}

impl Refusal {
    pub(crate) fn of(error: &DaemonError) -> Self {
        match error {
            DaemonError::Bridge(BridgeRefusal::Token) => Self::Token,
            DaemonError::Bridge(BridgeRefusal::Host { .. }) => Self::Host,
            DaemonError::Bridge(
                BridgeRefusal::Cleartext { .. } | BridgeRefusal::Untrusted { .. },
            ) => Self::NeedsTls,
            DaemonError::Incompatible(_) => Self::Incompatible,
            DaemonError::Offline(_) | DaemonError::Unreachable(_) => Self::Unreachable,
            _ => Self::Other,
        }
    }
}

/// What the daemon sent again when a session was attached again.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Resume {
    /// Only what came after the session's cursor: the transcript stands,
    /// and grows.
    Tail,
    /// The whole session, or all of it after its last saved entry: the
    /// transcript was rebuilt.
    Reset,
}

/// Why a [`crate::Client`] call failed.
#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error, uniffi::Error)]
pub enum ClientError {
    /// The machine's address isn't a bridge's.
    #[error("{message}")]
    InvalidAddress {
        /// What is wrong with it.
        message: String,
    },
    /// The token isn't a bridge's.
    #[error("not a bridge token")]
    InvalidToken,
    /// No machine of that ID was connected.
    #[error("no machine {machine}")]
    UnknownMachine {
        /// The ID asked for.
        machine: String,
    },
    /// The machine isn't connected now.
    #[error("{machine} isn't connected")]
    NotConnected {
        /// The machine.
        machine: String,
    },
    /// The session isn't attached.
    #[error("session {session} isn't attached")]
    NotAttached {
        /// The session.
        session: String,
    },
    /// The session has no such open request, or it closed.
    #[error("no open request {input}")]
    UnknownInput {
        /// The request.
        input: u64,
    },
    /// The answer doesn't fit the request: a choice it doesn't offer, or
    /// an empty secret.
    #[error("{message}")]
    InvalidAnswer {
        /// What doesn't fit.
        message: String,
    },
    /// The session's turn can't take it now: a prompt found a turn under
    /// way, or a steer found none.
    #[error("{message}")]
    Busy {
        /// The daemon's message.
        message: String,
    },
    /// The connection closed before the daemon answered: send it again
    /// once connected, with the same key for a prompt.
    #[error("the connection closed")]
    Closed,
    /// The daemon refused it.
    #[error("{message}")]
    Daemon {
        /// The daemon's message.
        message: String,
    },
}

impl From<DaemonError> for ClientError {
    fn from(error: DaemonError) -> Self {
        match error {
            DaemonError::Busy(message) => Self::Busy { message },
            DaemonError::Closed | DaemonError::Stopping(_) => Self::Closed,
            other => Self::Daemon {
                message: other.to_string(),
            },
        }
    }
}
