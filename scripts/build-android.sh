#!/usr/bin/env bash
# Builds rho-mobile-core for Android and writes its Kotlin bindings, both
# into android/core, the Gradle library the app uses:
#
#   scripts/build-android.sh                 # release, as the app ships
#   scripts/build-android.sh --test-support  # with FakeMachine, for tests
#
# A release goes in android/core/src/release and a --test-support build in
# android/core/src/debug, so a release of the app can't carry FakeMachine.
#
# ABIS picks the ABIs, "arm64-v8a x86_64" unless set. Needs Rust with both
# Android targets (mise.toml) and the NDK below, under ANDROID_HOME:
# `sdkmanager "ndk;29.0.14206865"`.
set -euo pipefail

cd "$(dirname "$0")/.."

ndk_version=29.0.14206865
# The app's minSdk (android/gradle/libs.versions.toml).
api=$(sed -n 's/^minSdk = "\(.*\)"$/\1/p' android/gradle/libs.versions.toml)

features=()
variant=release
case "${1:-}" in
  "") ;;
  --test-support)
    features=(--features test-support)
    variant=debug
    ;;
  *)
    echo "usage: $0 [--test-support]" >&2
    exit 2
    ;;
esac

ndk="${ANDROID_HOME:?set ANDROID_HOME to the Android SDK}/ndk/$ndk_version"
hosts=("$ndk"/toolchains/llvm/prebuilt/*)
bin="${hosts[0]}/bin"
if [[ ! -d "$bin" ]]; then
  echo "error: no NDK $ndk_version in $ANDROID_HOME" >&2
  exit 1
fi

lib=librho_mobile_core.so
out=android/core/src/$variant
rm -rf "$out"

library=
for abi in ${ABIS:-arm64-v8a x86_64}; do
  case "$abi" in
    arm64-v8a) target=aarch64-linux-android ;;
    x86_64) target=x86_64-linux-android ;;
    *)
      echo "error: unknown ABI $abi" >&2
      exit 2
      ;;
  esac
  clang="$bin/$target$api-clang"
  env_target=${target//-/_}
  # The shared library alone, not beside the rlib the Rust tests link:
  # with both, cargo can't run LTO.
  env "CC_$env_target=$clang" "AR_$env_target=$bin/llvm-ar" \
    "CARGO_TARGET_$(tr '[:lower:]' '[:upper:]' <<< "$env_target")_LINKER=$clang" \
    cargo rustc --locked --release -p rho-mobile-core --lib --crate-type cdylib \
    --target "$target" ${features[@]+"${features[@]}"}
  library=target/$target/release/$lib
  mkdir -p "$out/jniLibs/$abi"
  "$bin/llvm-strip" --strip-unneeded -o "$out/jniLibs/$abi/$lib" "$library"
  echo "$abi: $(du -h "$out/jniLibs/$abi/$lib" | cut -f1)"
done

# The bindings, from the last library before stripping: UniFFI reads them
# from its metadata, which is the same for every ABI.
cargo run --locked --quiet -p uniffi-bindgen-kotlin -- \
  generate --language kotlin --no-format --out-dir "$out/kotlin" "$library"
