use crate::machines::SavedMachine;
use nsh_core::prelude::*;
use rho_mobile_core::{Client, ConnectionState, Machine};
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
}

impl Live {
    pub(crate) fn new() -> Self {
        Self {
            client: signal_with(Arc::new(Client::new()), SignalEquals::Never),
            machines: signal(Vec::new()),
        }
    }
    pub(crate) fn machines(self) -> Signal<Vec<LiveMachine>> {
        self.machines
    }
    pub(crate) fn add(self, machine: SavedMachine, token: String) {
        if self
            .client
            .get()
            .connect(&Machine {
                id: machine.id.clone(),
                address: machine.address.clone(),
                token,
            })
            .is_ok()
        {
            self.machines.update(|rows| {
                rows.retain(|row| row.saved.id != machine.id);
                rows.push(LiveMachine {
                    saved: machine,
                    state: ConnectionState::Connecting,
                });
            });
        }
    }
}
