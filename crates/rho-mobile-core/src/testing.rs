//! A machine for the app's own tests: rho-ui-core's fake daemon behind its
//! fake bridge, in the app's process, so an XCTest in the Simulator can
//! drive the real [`crate::Client`] through the Swift bindings. Only a
//! `test-support` build has it, which the app never ships.

use std::path::PathBuf;

use rho_ui_core::{
    fake_bridge::FakeBridge,
    fake_daemon::{FakeDaemon, Script},
};

use crate::client::Machine;

/// The token the fake bridge takes: any well-formed one.
const TOKEN: &str = "rho_daemon_0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a";

/// rho-ui-core's fake daemon behind its fake bridge on 127.0.0.1. It runs
/// until dropped.
#[derive(Debug, uniffi::Object)]
pub struct FakeMachine {
    bridge: FakeBridge,
    daemon: FakeDaemon,
}

#[uniffi::export]
impl FakeMachine {
    /// Starts one, with the fake daemon's saved sessions.
    ///
    /// # Panics
    ///
    /// If the OS refuses a temporary directory, a socket or a thread.
    #[uniffi::constructor]
    pub fn start() -> Self {
        short_temp_dir();
        let daemon = FakeDaemon::start(Script::default());
        let bridge = FakeBridge::start(daemon.socket(), TOKEN);
        Self { bridge, daemon }
    }

    /// The machine to hand [`crate::Client::connect`], named `id`.
    pub fn machine(&self, id: String) -> Machine {
        Machine {
            id,
            address: self.bridge.address().to_string(),
            token: TOKEN.to_owned(),
        }
    }

    /// How many prompts started a turn in session `session`.
    pub fn prompts(&self, session: &str) -> u64 {
        u64::try_from(self.daemon.prompts(session)).unwrap_or(u64::MAX)
    }
}

/// Points temporary files at `/tmp`. The fake daemon's socket goes under
/// its temporary rho home, and an iOS app's own temporary directory, deep
/// in the Simulator's device folder, makes a socket path longer than Unix
/// allows (104 bytes). The Simulator shares the Mac's `/tmp`; a device has
/// none, but the fake never runs on one.
fn short_temp_dir() {
    let tmp = PathBuf::from("/tmp");
    if std::env::temp_dir().as_os_str().len() > 40 && tmp.is_dir() {
        let _ = tempfile::env::override_temp_dir(&tmp);
    }
}
