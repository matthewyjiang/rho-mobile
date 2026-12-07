//! The rho app's Rust core: one [`Client`] over rho-ui-core, built with the
//! bridge transport alone, for the iOS app now and the Android app later.
//!
//! The app pairs with a machine by its pairing string ([`pair`]),
//! connects to each machine's WebSocket bridge with the token it keeps,
//! reads one stream of events ([`Client::next_event`]), and acts
//! with plain async methods. Every type here is owned and `Send + Sync`,
//! and binds to Swift through UniFFI's proc macros: the [`Client`] and
//! [`PromptKey`] as objects, the rest as records and enums.

mod client;
mod event;
mod link;
mod pairing;
pub mod session_list;
mod snapshot;
#[cfg(feature = "test-support")]
mod testing;
mod words;

pub use client::{Client, InputReply, Machine, PromptKey};
pub use event::{ClientError, ClientEvent, ConnectionState, DetachReason, ListState, Resume};
pub use pairing::{pair, PairFailure, PairedMachine};
/// rho-ui-core's own, which the app sees as they are (`event.rs`).
pub use rho_ui_core::{
    BridgeRefusal, CertificateProblem, ConnectionFailure, KeychainError, RestartCost,
};
pub use session_list::{Activity, SessionRow};
pub use snapshot::{
    InputForm, InputOption, InputPrompt, OptionKind, QuestionOption, QuestionPrompt, ToolState,
    Transcript, TranscriptEntry, TurnState,
};
#[cfg(feature = "test-support")]
pub use testing::{FakeDevice, FakeMachine};
pub use words::certificate_words;

uniffi::setup_scaffolding!();
