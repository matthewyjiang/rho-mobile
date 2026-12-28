use base64::{
    Engine,
    engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD},
};
use serde::Deserialize;
use x25519_dalek::{X25519_BASEPOINT_BYTES, x25519};

#[derive(Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SavedMachine {
    pub id: String,
    pub address: String,
    pub label: String,
    #[serde(default)]
    alternate_token: bool,
    #[serde(default)]
    pub push_on: bool,
    push_record: Option<PushRecord>,
}

#[derive(Clone, Deserialize)]
struct PushRecord {
    fingerprint: Option<String>,
    redeemed: bool,
    receipt: String,
}

impl SavedMachine {
    // Swift restores cleanup ownership only for this credential's receipt.
    pub fn can_register(&self, token: &str) -> bool {
        use sha2::{Digest, Sha256};
        self.push_on
            && self.push_record.as_ref().is_some_and(|record| {
                (record.receipt == "registered"
                    || (record.redeemed && record.receipt == "attempted"))
                    && record.fingerprint.as_ref() == Some(&STANDARD.encode(Sha256::digest(token)))
            })
    }

    pub fn token_account(&self) -> String {
        if self.alternate_token {
            format!("{}.alternate", self.id)
        } else {
            self.id.clone()
        }
    }

    pub fn committed_key(&self, data: &[u8]) -> Option<[u8; 32]> {
        #[derive(Deserialize)]
        struct Rotation {
            alternate: bool,
            before: String,
            after: String,
        }
        if let Ok(raw) = data.try_into() {
            return Some(raw);
        }
        let rotation: Rotation = serde_json::from_slice(data).ok()?;
        let encoded = if rotation.alternate == self.alternate_token {
            rotation.before
        } else {
            rotation.after
        };
        STANDARD.decode(encoded).ok()?.try_into().ok()
    }
}

pub fn public_key(key: [u8; 32]) -> String {
    URL_SAFE_NO_PAD.encode(x25519(key, X25519_BASEPOINT_BYTES))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn machines_file_commits_both_the_token_slot_and_the_rotation() {
        let machines: Vec<SavedMachine> = serde_json::from_str(
            r#"[
            {"id":"A","address":"a","label":"Old"},
            {"id":"B","address":"b","label":"New","pushOn":true,"alternateToken":true}
        ]"#,
        )
        .unwrap();
        assert!(!machines[0].push_on);
        assert!(machines[1].push_on);
        assert_eq!(machines[0].token_account(), "A");
        assert_eq!(machines[1].token_account(), "B.alternate");
        let rotation = br#"{"alternate":true,"before":"AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=","after":"AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI="}"#;
        assert_eq!(machines[0].committed_key(rotation), Some([2; 32]));
        assert_eq!(machines[1].committed_key(rotation), Some([1; 32]));
        assert_eq!(machines[1].committed_key(&[3; 32]), Some([3; 32]));
        assert_eq!(machines[1].committed_key(&[3; 31]), None);
        assert_eq!(
            machines[1].committed_key(br#"{"alternate":true,"before":"AQ==","after":"Ag=="}"#),
            None
        );
    }

    #[test]
    fn only_refresh_registrations_swift_can_remove() {
        let mut machine: SavedMachine = serde_json::from_str(
            r#"{
            "id":"A","address":"a","label":"A","pushOn":true,
            "pushRecord":{"fingerprint":"ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=",
                          "redeemed":false,"receipt":"registered"}
        }"#,
        )
        .unwrap();
        assert!(machine.can_register("abc"));
        assert!(!machine.can_register("replacement"));
        machine.push_on = false;
        assert!(!machine.can_register("abc"));
        machine.push_on = true;
        machine.push_record.as_mut().unwrap().receipt = "attempted".into();
        assert!(!machine.can_register("abc"));
        machine.push_record.as_mut().unwrap().redeemed = true;
        assert!(machine.can_register("abc"));
        machine.push_record.as_mut().unwrap().receipt = "idle".into();
        assert!(!machine.can_register("abc"));
    }

    #[test]
    fn rfc7748_alice_as_unpadded_base64url() {
        let key = STANDARD
            .decode("dwdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LCo=")
            .unwrap();
        assert_eq!(
            public_key(key.try_into().unwrap()),
            "hSDwCYkwp1R0i33ctD73Wg2_Og0mOBr066SpjqqbTmo"
        );
    }
}

#[cfg(test)]
#[path = "keep.rs"]
mod keep;
