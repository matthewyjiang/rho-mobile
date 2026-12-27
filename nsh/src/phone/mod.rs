#![cfg(target_os = "ios")]

mod apns;
mod keychain;
mod model;

use crate::design::{BODY, ink};
use model::SavedMachine;
use nsh_core::prelude::*;
use objc2_foundation::NSHomeDirectory;
use rho_mobile_core::{Client, ClientEvent, ConnectionState, Machine, PushEnvironment};
use std::path::PathBuf;

pub(crate) use apns::observe;
type Check<T> = Result<T, &'static str>;
const PUSH_ENVIRONMENT: PushEnvironment = PushEnvironment::Production;

fn machines() -> Check<Vec<SavedMachine>> {
    let path = PathBuf::from(NSHomeDirectory().to_string())
        .join("Library/Application Support/machines.json");
    let data = std::fs::read(path).map_err(|_| "Machines unavailable")?;
    serde_json::from_slice(&data).map_err(|_| "Invalid machines file")
}

async fn register(machine: SavedMachine, status: Signal<&'static str>) -> Check<()> {
    let token = keychain::token(&machine)?;
    if !machine.can_register(&token) {
        return Err("Registration unavailable");
    }
    status.set(REQUESTING);
    let device = apns::device_token().await?;
    status.set("Connecting");
    let client = Client::new();
    client
        .connect(&Machine {
            token,
            id: machine.id.clone(),
            address: machine.address.clone(),
        })
        .map_err(|_| "Invalid pairing")?;
    loop {
        match client.next_event().await {
            ClientEvent::Connection {
                state: ConnectionState::Connected,
                ..
            } => break,
            ClientEvent::Connection {
                state: ConnectionState::Failed { .. },
                ..
            } => return Err("Connection failed"),
            _ => {}
        }
    }
    status.set("Registering");
    let pairing = client
        .machine_pairing(&machine.id)
        .ok_or("Pairing unavailable")?;
    let key = keychain::push_key(&machine)?;
    client
        .register_push(&machine.id, pairing, &device, PUSH_ENVIRONMENT, &key)
        .await
        .map_err(|_| "Registration failed")?;
    Ok(())
}

const REQUESTING: &str = "Requesting notifications · Cancel";

fn row(machine: SavedMachine, busy: Signal<bool>) -> impl IntoElement {
    let token = keychain::token(&machine);
    let read = token.is_ok();
    let eligible = token
        .as_ref()
        .is_ok_and(|token| machine.can_register(token));
    let label = token.map_or_else(|error| error, |_| "Token read");
    let row = view().child(text(format!("{} · {label}", machine.label)).text_color(ink));
    if !read {
        return row;
    }
    if !machine.push_on {
        return row.child(text("Notifications off").text_color(crate::design::quiet));
    }
    if !eligible {
        return row.child(text("Registration unavailable").text_color(crate::design::quiet));
    }
    let status = signal("Register notifications");
    let task = stored(None::<Spawned<()>>);
    let press = move || {
        if status.get() == REQUESTING {
            if let Some(pending) = task.with(Option::take) {
                pending.cancel();
            }
            status.set("Register notifications");
            busy.set(false);
        } else if !busy.get() {
            busy.set(true);
            let machine = machine.clone();
            let pending = spawn(async move {
                let result = register(machine, status).await;
                status.set(result.map_or_else(|error| error, |_| "Registered"));
                busy.set(false);
            });
            task.with(|slot| *slot = Some(pending));
        }
    };
    row.child(
        nsh_base::button()
            .min_h(px(56.0))
            .justify_center()
            .on_press(press)
            .child(text(move || status.get()).text_color(move || nsh_base::theme().primary)),
    )
}

pub(crate) const TITLE: &str = "Keychain and notifications";

pub(crate) fn screen(checking: Signal<bool>) -> impl IntoElement {
    let mut body = view().p_4().gap_3();
    for (name, shared) in [("Default", false), ("Shared", true)] {
        let result = keychain::round_trip(shared).map_or_else(|error| error, |_| "Passed");
        body = body.child(text(format!("{name} Keychain · {result}")).text_color(ink));
    }
    let busy = signal(false);
    match machines() {
        Err(error) => body = body.child(text(error).text_color(ink)),
        Ok(list) if list.is_empty() => body = body.child(text("No machines").text_color(ink)),
        Ok(list) => body = body.children(list.into_iter().map(|machine| row(machine, busy))),
    }
    view()
        .flex_1()
        .child(
            view()
                .flex_row()
                .items_center()
                .px_4()
                .border_b_1()
                .border_color(move || nsh_base::theme().border)
                .child(
                    text(TITLE)
                        .text_size(BODY)
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(ink)
                        .flex_1(),
                )
                .child(
                    nsh_base::button()
                        .min_w(px(48.0))
                        .min_h(px(56.0))
                        .justify_center()
                        .on_press(move || checking.set(false))
                        .child(
                            text("Done")
                                .text_size(BODY)
                                .text_color(move || nsh_base::theme().primary),
                        ),
                ),
        )
        .child(scroll().flex_1().child(body))
}
