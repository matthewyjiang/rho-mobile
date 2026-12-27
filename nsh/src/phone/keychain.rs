use std::ptr;

use super::{
    Check,
    model::{SavedMachine, public_key},
};
use core_foundation::{
    base::{CFType, TCFType},
    boolean::CFBoolean,
    bundle::CFBundle,
    data::CFData,
    dictionary::CFDictionary,
    string::{CFString, CFStringRef},
};
use security_framework_sys::{
    access_control::kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, base, item::*,
    keychain_item::*,
};

// Not exposed by security-framework-sys 2.17 (SecItem.h).
unsafe extern "C" {
    static kSecAttrAccessible: CFStringRef;
    static kSecMatchLimitOne: CFStringRef;
}

type Attributes = Vec<(CFString, CFType)>;

fn group() -> Check<String> {
    CFBundle::main_bundle()
        .info_dictionary()
        .find(&CFString::new("RhoKeychainAccessGroup"))
        .and_then(|value| value.downcast::<CFString>())
        .map(|value| value.to_string())
        .filter(|value| {
            value.ends_with(".com.matthewyjiang.rho.shared")
                && !value.starts_with('.')
                && !value.contains("$(")
        })
        .ok_or("Shared group missing")
}

// SAFETY: all arguments here are immortal CFString constants from SecItem.h.
unsafe fn string(key: CFStringRef) -> CFString {
    unsafe { CFString::wrap_under_get_rule(key) }
}

fn query(service: &str, account: &str, group: Option<&str>) -> Attributes {
    unsafe {
        let mut attrs = vec![
            (
                string(kSecClass),
                string(kSecClassGenericPassword).into_CFType(),
            ),
            (
                string(kSecAttrService),
                CFString::new(service).into_CFType(),
            ),
            (
                string(kSecAttrAccount),
                CFString::new(account).into_CFType(),
            ),
        ];
        if let Some(group) = group {
            attrs.push((
                string(kSecAttrAccessGroup),
                CFString::new(group).into_CFType(),
            ));
        }
        attrs
    }
}

fn read(mut attrs: Attributes) -> Check<Option<Vec<u8>>> {
    unsafe {
        attrs.push((
            string(kSecReturnData),
            CFBoolean::true_value().into_CFType(),
        ));
        attrs.push((
            string(kSecMatchLimit),
            string(kSecMatchLimitOne).into_CFType(),
        ));
        let query = CFDictionary::from_CFType_pairs(&attrs);
        let mut result = ptr::null();
        match SecItemCopyMatching(query.as_concrete_TypeRef(), &mut result) {
            base::errSecItemNotFound => Ok(None),
            base::errSecSuccess if !result.is_null() => CFType::wrap_under_create_rule(result)
                .downcast_into::<CFData>()
                .map(|data| Some(data.bytes().to_vec()))
                .ok_or("Invalid Keychain data"),
            _ => Err("Keychain read failed"),
        }
    }
}

fn add(mut attrs: Attributes, data: &[u8]) -> i32 {
    unsafe {
        attrs.extend([
            (
                string(kSecValueData),
                CFData::from_buffer(data).into_CFType(),
            ),
            (
                string(kSecAttrAccessible),
                string(kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly).into_CFType(),
            ),
            (
                string(kSecAttrSynchronizable),
                CFBoolean::false_value().into_CFType(),
            ),
        ]);
        let query = CFDictionary::from_CFType_pairs(&attrs);
        SecItemAdd(query.as_concrete_TypeRef(), ptr::null_mut())
    }
}

pub(super) fn token(machine: &SavedMachine) -> Check<String> {
    let data = read(query(
        "com.matthewyjiang.rho.bridge",
        &machine.token_account(),
        None,
    ))?
    .ok_or("Token missing")?;
    String::from_utf8(data).map_err(|_| "Invalid token")
}

pub(super) fn push_key(machine: &SavedMachine) -> Check<String> {
    let group = group()?;
    let item = || query("com.matthewyjiang.rho.push", &machine.id, Some(&group));
    let data = match read(item())? {
        Some(data) => data,
        None => {
            let mut key = [0; 32];
            getrandom::fill(&mut key).map_err(|_| "Key generation failed")?;
            match add(item(), &key) {
                base::errSecSuccess | base::errSecDuplicateItem => {
                    read(item())?.ok_or("Push key missing")?
                }
                _ => return Err("Push key save failed"),
            }
        }
    };
    let key = machine.committed_key(&data).ok_or("Invalid push key")?;
    if data.len() != key.len() {
        // Like PushKeychain.recover: the extension only reads raw keys.
        let query = CFDictionary::from_CFType_pairs(&item());
        let update = CFDictionary::from_CFType_pairs(&[(
            unsafe { string(kSecValueData) },
            CFData::from_buffer(&key),
        )]);
        if unsafe { SecItemUpdate(query.as_concrete_TypeRef(), update.as_concrete_TypeRef()) }
            != base::errSecSuccess
        {
            return Err("Key recovery failed");
        }
    }
    Ok(public_key(key))
}

pub(super) fn round_trip(shared: bool) -> Check<()> {
    let group = shared.then(group).transpose()?;
    let item = || {
        query(
            "com.matthewyjiang.rho.nsh-check",
            if shared { "shared" } else { "default" },
            group.as_deref(),
        )
    };
    let delete =
        || unsafe { SecItemDelete(CFDictionary::from_CFType_pairs(&item()).as_concrete_TypeRef()) };
    if !matches!(delete(), base::errSecSuccess | base::errSecItemNotFound) {
        return Err("Reset failed");
    }
    if add(item(), b"check") != base::errSecSuccess {
        return Err("Add failed");
    }
    let result = read(item());
    if delete() != base::errSecSuccess || read(item())?.is_some() {
        return Err("Delete failed");
    }
    if result?.as_deref() != Some(b"check") {
        return Err("Read failed");
    }
    Ok(())
}
