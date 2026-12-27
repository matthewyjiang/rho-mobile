//! The build host can run the fake daemon. A sandboxed phone cannot bind
//! its Unix socket. Embed the client's snapshot, not a second event decoder.
use std::{env, fs, path::PathBuf};

fn main() {
    println!("cargo::rerun-if-changed=fixtures");
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let mut recordings = String::from("const RECORDINGS: &[(&str, &str, &[u8])] = &[\n");
    for file in fs::read_dir("fixtures").unwrap() {
        let path = file.unwrap().path();
        if path.extension().is_none_or(|ext| ext != "jsonl") {
            continue;
        }
        let name = path.file_name().unwrap().to_str().unwrap();
        let (title, bytes) =
            rho_mobile_core::recorded_timeline(&fs::read_to_string(&path).unwrap());
        fs::write(out.join(name), bytes).unwrap();
        recordings.push_str(&format!(
            "({name:?}, {title:?}, include_bytes!({name:?})),\n"
        ));
    }
    recordings.push_str("];\n");
    fs::write(out.join("recordings.rs"), recordings).unwrap();
}
