use rho_mobile_core::BridgeRefusal;

#[derive(Clone, PartialEq)]
pub(crate) struct SavedMachine {
    pub id: String,
    pub address: String,
    pub label: String,
}

#[cfg_attr(
    not(target_os = "ios"),
    allow(dead_code, reason = "only iPhone reads saved credentials")
)]
pub(crate) enum Token {
    Kept(String),
    Refused(BridgeRefusal),
}

#[cfg(not(target_os = "ios"))]
pub(crate) fn load() -> Vec<(SavedMachine, Token)> {
    Vec::new()
}

#[cfg(target_os = "ios")]
pub(crate) fn load() -> Vec<(SavedMachine, Token)> {
    use crate::phone;
    phone::machines()
        .unwrap_or_default()
        .into_iter()
        .map(|machine| {
            let token = match phone::keychain::token(&machine) {
                Ok(value) => {
                    let _ = phone::keep::recover(&phone::keychain::Device, &machine);
                    Token::Kept(value)
                }
                Err("Token missing") => Token::Refused(BridgeRefusal::NoToken),
                Err(_) => Token::Refused(BridgeRefusal::Keychain(
                    rho_mobile_core::KeychainError::Locked,
                )),
            };
            (
                SavedMachine {
                    id: machine.id,
                    address: machine.address,
                    label: machine.label,
                },
                token,
            )
        })
        .collect()
}

#[cfg(target_os = "ios")]
pub(crate) fn check_readable() -> Result<(), crate::phone::keep::KeepError> {
    crate::phone::keep::check_readable(&crate::phone::machines_path())
}

#[cfg(target_os = "ios")]
pub(crate) fn keep(
    paired: &rho_mobile_core::PairedMachine,
) -> Result<SavedMachine, crate::phone::keep::KeepError> {
    use crate::phone;
    let machine = phone::keep::keep(&phone::machines_path(), &phone::keychain::Device, paired)?;
    Ok(SavedMachine {
        id: machine.id,
        address: machine.address,
        label: machine.label,
    })
}
