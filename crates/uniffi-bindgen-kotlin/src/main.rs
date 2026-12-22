//! UniFFI's bindings generator, as `scripts/build-android.sh` runs it for
//! Kotlin.

fn main() {
    uniffi::uniffi_bindgen_main();
}
