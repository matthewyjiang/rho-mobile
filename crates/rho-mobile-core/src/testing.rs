//! A machine for the app's own tests: rho-ui-core's fake daemon behind its
//! fake bridge, in the app's process, so an XCTest in the Simulator can
//! drive the real [`crate::Client`] through the Swift bindings, or in the
//! UI tests' runner, beside the app it drives. Only a `test-support` build
//! has it, which the app never ships.

use std::{path::PathBuf, sync::Mutex};

use rho_ui_core::{
    fake_bridge::FakeBridge,
    fake_daemon::{FakeDaemon, Script},
    SessionId,
};

use crate::{client::Machine, lock};

/// The picture [`FakeMachine::save_pictures_session`] puts in a session's
/// folder: a white square on blue, 640 x 320.
const PLOT: &[u8] = include_bytes!("testing/plot.png");

/// The token the fake bridge takes: any well-formed one.
const TOKEN: &str = "rho_daemon_0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a";

/// rho-ui-core's fake daemon behind its fake bridge on 127.0.0.1. It runs
/// until dropped.
#[derive(Debug, uniffi::Object)]
pub struct FakeMachine {
    bridge: FakeBridge,
    daemon: FakeDaemon,
    /// The folders of the sessions it saved, removed with it.
    folders: Mutex<Vec<tempfile::TempDir>>,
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
        Self {
            bridge,
            daemon,
            folders: Mutex::default(),
        }
    }

    /// Saves session `id`, titled `title`, in a folder of its own that
    /// holds `plot.png`, the picture the prompt "pictures" names, and not
    /// `missing.png`, the other one it names.
    ///
    /// # Panics
    ///
    /// If the OS refuses a temporary directory, or the picture in it.
    pub fn save_pictures_session(&self, id: &str, title: &str) {
        let folder = tempfile::tempdir().expect("a temporary directory");
        std::fs::write(folder.path().join("plot.png"), PLOT).expect("the picture is written");
        self.daemon.save_session(id, folder.path(), title);
        lock(&self.folders).push(folder);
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

    /// How many clients follow session `session` now: one that closed its
    /// connection, as the app does in the background, no longer does.
    pub fn followers(&self, session: &str) -> u64 {
        u64::try_from(self.daemon.followers(session)).unwrap_or(u64::MAX)
    }

    /// How many times a client following session `session` again got only
    /// the events after its cursor in the daemon's stream
    /// ([`crate::Resume::Tail`]), not the session replayed.
    pub fn tails(&self, session: &str) -> u64 {
        u64::try_from(self.daemon.tails(session)).unwrap_or(u64::MAX)
    }

    /// Runs a turn of the daemon's own in idle session `session`, as when
    /// background work it waited on finished: a card, a read, and the reply
    /// `reply`.
    ///
    /// # Panics
    ///
    /// If the daemon has no session `session`, or it runs a turn: the test
    /// has a bug.
    pub fn deliver(&self, session: &str, reply: &str) {
        self.daemon.deliver(&SessionId::from(session), reply);
    }

    /// Its version-1 pairing string, on the machine `name`: the token it
    /// takes, as `rho daemon bridge pair` prints it.
    pub fn pairing(&self, name: &str) -> String {
        FakeBridge::pairing(&self.bridge.address().to_string(), TOKEN, name)
    }

    /// A version-2 pairing string, on the machine `name`, with a one-time
    /// code it mints now.
    pub fn pairing_code(&self, name: &str) -> String {
        self.bridge
            .pairing_code(&self.bridge.address().to_string(), name)
    }

    /// Lets every code minted so far and not yet redeemed expire.
    pub fn expire_codes(&self) {
        self.bridge.expire_codes();
    }

    /// Each device that redeemed a code, in order.
    pub fn paired(&self) -> Vec<FakeDevice> {
        self.bridge
            .paired()
            .into_iter()
            .map(|(name, platform)| FakeDevice { name, platform })
            .collect()
    }
}

/// A device that redeemed one of a [`FakeMachine`]'s codes, as it named
/// itself.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FakeDevice {
    /// The name it gave.
    pub name: String,
    /// The platform it gave, such as `ios`.
    pub platform: Option<String>,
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
