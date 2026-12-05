//! What the [`crate::Client`] tells the app, one event at a time
//! ([`crate::Client::next_event`]), and its errors.

use rho_ui_core::{
    BridgeRefusal, ConnectionFailure, DaemonError, KeychainError, LocalNetwork, RestartCost,
};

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
    /// Dialing it for the first time, or again after it failed or the app
    /// resumed it.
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
    /// Connecting failed, or the network failed every try until the first
    /// connect's deadline: nothing dials it again until
    /// [`crate::Client::resume_now`].
    Failed {
        /// What the user is told and offered, as rho-ui-core reads it
        /// ([`ConnectionFailure::of`]).
        failure: ConnectionFailure,
    },
}

// rho-ui-core's connection failure crosses the FFI as itself: each
// `uniffi::remote` item below restates a rho-ui-core type for UniFFI,
// which derives its FFI form from that and emits nothing else. The
// generated code names every variant and field, so the build fails when
// rho-ui-core's type and its restatement here differ.

/// Why a machine's daemon isn't connected, as the app tells the user:
/// rho-ui-core decides it ([`ConnectionFailure::of`]).
#[uniffi::remote(Enum)]
pub enum ConnectionFailure {
    /// The daemon speaks an older protocol; restarting it into the rho
    /// installed there may help.
    OlderDaemon {
        /// What the restart would cut short, when the daemon said.
        cost: Option<RestartCost>,
    },
    /// The rho installed there is older than the app, and must be updated.
    OlderRho,
    /// The daemon speaks a newer protocol: the app must be updated.
    NewerDaemon,
    /// The machine's bridge refused the app: what the user fixes in the
    /// machine's settings.
    Refused(BridgeRefusal),
    /// The daemon didn't come back from a restart in time; why the last
    /// try failed, in rho's words.
    NotBack(String),
    /// Couldn't connect, or the connection closed; why, in rho's words.
    Failed(String),
    /// The daemon stopped.
    Stopped,
}

/// What restarting a daemon would cut short.
#[uniffi::remote(Record)]
pub struct RestartCost {
    /// Turns under way or waiting for a person, logins, and sessions with
    /// background work.
    pub in_progress: u64,
    /// Other clients connected.
    pub clients: u64,
}

/// Why a machine's bridge refused the app.
#[uniffi::remote(Enum)]
pub enum BridgeRefusal {
    /// The bridge doesn't know the token, or it was revoked.
    Token,
    /// The bridge doesn't allow the address's host name.
    Host {
        /// The name the address uses.
        name: String,
    },
    /// `ws://` would carry the token over a private network that isn't
    /// loopback or Tailscale: the address needs `wss://`.
    Untrusted {
        /// The address's host.
        host: String,
        /// A network the user may trust instead. Always none in the app,
        /// which trusts no local network (rho-ui-core's `lan-trust` is off).
        network: Option<LocalNetwork>,
    },
    /// `ws://` would carry the token over the internet: it needs `wss://`.
    Cleartext {
        /// The address's host.
        host: String,
    },
    /// No token for the machine. Never for a token the app hands in.
    NoToken,
    /// The keychain couldn't be read. Never for a token the app hands in.
    Keychain(KeychainError),
}

/// Why the keychain couldn't be used. Never in the app, which hands
/// rho-ui-core its token.
#[uniffi::remote(Enum)]
pub enum KeychainError {
    /// There is none to use.
    Missing,
    /// It is locked.
    Locked,
    /// It failed otherwise, in its own words.
    Failed(String),
}

// A local network, as rho-ui-core writes it: `192.168.1.0/24 via
// 3c:84:6a:01:02:03`.
uniffi::custom_type!(LocalNetwork, String, {
    remote,
    lower: |network| network.to_string(),
    try_lift: |text| LocalNetwork::parse(&text)
        .ok_or_else(|| uniffi::deps::anyhow::anyhow!("not a local network: {text}")),
});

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
