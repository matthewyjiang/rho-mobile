//! Push registration through the `Client`, against rho-ui-core's fake
//! daemon behind a fake bridge set up for it: each paired device registers
//! on its own token where the daemon sends push, a push token moves to the
//! device that registers it last, and a revoke drops the revoked device's
//! registration. The calls run on smol's executor, not Tokio, as Swift's
//! drives them in the app.

use std::{future::Future, time::Duration};

use rho_mobile_core::{
    pair, Client, ClientError, ClientEvent, ConnectionState, FakeMachine, Machine, PushEnvironment,
    PushRegistration,
};
use rho_ui_core::{
    fake_bridge::FakeBridge,
    fake_daemon::{DeviceMethods, FakeDaemon, Script},
};
use smol::block_on;

const WAIT: Duration = Duration::from_secs(10);

/// The device the fake bridge's first token stands for.
const DESKTOP: &str = rho_ui_core::fake_bridge::DEVICE;

/// An APNs device token, as hex.
const TOKEN: &str = "0a1b2c3d";

/// An X25519 public key: 32 bytes, unpadded base64url.
const KEY: &str = "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA";

async fn within<T>(what: &str, future: impl Future<Output = T>) -> T {
    let timeout = async {
        smol::Timer::after(WAIT).await;
        None
    };
    smol::future::or(async { Some(future.await) }, timeout)
        .await
        .unwrap_or_else(|| panic!("{what} took over {WAIT:?}"))
}

/// A client connected to `machine`.
fn connected(machine: &Machine) -> Client {
    let client = Client::new();
    client.connect(machine).expect("a valid machine");
    let state = block_on(within("the connection settles", async {
        loop {
            if let ClientEvent::Connection { state, .. } = client.next_event().await {
                if matches!(
                    state,
                    ConnectionState::Connected | ConnectionState::Failed { .. }
                ) {
                    return state;
                }
            }
        }
    }));
    assert_eq!(state, ConnectionState::Connected, "the client connects");
    client
}

/// A client connected to a fresh fake daemon run as `script`, behind a
/// bridge set up for it.
fn connected_to(script: Script) -> (FakeDaemon, FakeBridge, Client) {
    let token = format!("rho_daemon_{}", "0a".repeat(32));
    let fake = FakeDaemon::start(script);
    let bridge = FakeBridge::set_up(&fake, &token);
    let client = connected(&Machine {
        id: "devbox".to_owned(),
        address: bridge.address().to_string(),
        token,
    });
    (fake, bridge, client)
}

/// `client` registers [`TOKEN`] and [`KEY`] in `environment`.
async fn register(
    client: &Client,
    environment: PushEnvironment,
) -> Result<PushRegistration, ClientError> {
    within(
        "a registration",
        client.register_push("devbox", TOKEN, environment, KEY),
    )
    .await
}

async fn unregister(client: &Client) -> Result<bool, ClientError> {
    within("an unregistration", client.unregister_push("devbox")).await
}

fn registered(device: &str, moved_from: Option<&str>) -> PushRegistration {
    PushRegistration {
        device: device.to_owned(),
        moved_from: moved_from.map(str::to_owned),
    }
}

/// Where the daemon sends push, each device registers on its own token,
/// and again, which replaces its registration. The same push token
/// registered from another device moves to it; unregistering says whether
/// the device was registered. A revoked device's registration goes with
/// it, so its token is on no device when registered again.
#[test]
fn a_device_registers_for_push_where_its_machine_sends_it() {
    let fake = FakeMachine::start();
    let desktop = connected(&fake.machine("devbox".to_owned()));
    let paired = block_on(within(
        "the redeem",
        pair(
            fake.pairing_code("devbox"),
            "iPhone".to_owned(),
            "phone".to_owned(),
        ),
    ))
    .expect("the code pairs");
    let phone = connected(&Machine {
        id: "devbox".to_owned(),
        address: paired.address,
        token: paired.token,
    });
    assert!(phone.sends_push("devbox"), "push is set up");
    block_on(async {
        assert_eq!(
            register(&desktop, PushEnvironment::Sandbox).await,
            Ok(registered(DESKTOP, None))
        );
        assert_eq!(
            register(&desktop, PushEnvironment::Production).await,
            Ok(registered(DESKTOP, None)),
            "registering again replaces its own"
        );
        assert_eq!(
            register(&phone, PushEnvironment::Production).await,
            Ok(registered("iPhone", Some(DESKTOP))),
            "the token moves to the phone"
        );
        assert_eq!(unregister(&desktop).await, Ok(false), "the token moved");
        assert_eq!(unregister(&phone).await, Ok(true));
        assert_eq!(unregister(&phone).await, Ok(false), "and is gone");

        assert_eq!(
            register(&phone, PushEnvironment::Production).await,
            Ok(registered("iPhone", None))
        );
        within("a revoke", desktop.revoke_device("devbox", "iPhone"))
            .await
            .expect("the revoke");
        assert_eq!(
            register(&desktop, PushEnvironment::Production).await,
            Ok(registered(DESKTOP, None)),
            "the revoked phone's registration went with it"
        );
    });
}

/// A daemon whose machine has no push set up doesn't send it, nor does a
/// machine the client doesn't have.
#[test]
fn a_machine_without_push_set_up_sends_none() {
    let (_fake, _bridge, client) = connected_to(Script {
        devices: DeviceMethods::NoPush,
        ..Script::default()
    });
    assert!(!client.sends_push("devbox"));
    assert!(!client.sends_push("nowhere"));
}

/// A registration rho refuses says why in rho's words, and carries neither
/// the push token nor the key: a token that isn't one, a padded key, a
/// daemon from before push. A machine the client doesn't have registers
/// nothing.
#[test]
fn a_refused_registration_says_why_without_the_secrets() {
    let refused = |script: Script, token: &str, key: &str| {
        let (_fake, _bridge, client) = connected_to(script);
        let registered = block_on(within(
            "a registration",
            client.register_push("devbox", token, PushEnvironment::Production, key),
        ));
        let Err(ClientError::Daemon { message }) = registered else {
            panic!("the daemon refuses: {registered:?}");
        };
        assert!(
            [token, key, TOKEN, KEY]
                .iter()
                .all(|secret| !message.contains(secret)),
            "no secret in {message:?}"
        );
        message
    };
    let message = refused(Script::default(), "not a token!", KEY);
    assert!(message.contains("push token"), "names the token: {message}");
    let message = refused(Script::default(), TOKEN, &format!("{KEY}="));
    assert!(message.contains("push key"), "names the key: {message}");
    let old = Script {
        devices: DeviceMethods::Missing,
        ..Script::default()
    };
    assert_eq!(
        refused(old, TOKEN, KEY),
        "this machine's rho is too old to send push notifications"
    );

    let client = Client::new();
    assert_eq!(
        block_on(client.register_push("nowhere", TOKEN, PushEnvironment::Production, KEY)),
        Err(ClientError::UnknownMachine {
            machine: "nowhere".to_owned()
        })
    );
}
