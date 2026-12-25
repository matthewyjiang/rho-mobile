#!/usr/bin/env bash
# Builds rho-mobile-core for an iPhone and the Simulator, writes its Swift
# bindings, and packages both as apple/RhoMobileCore: a local Swift package
# around RhoMobileCore.xcframework, which the Xcode app adds.
#
#   scripts/build-xcframework.sh                 # release, as the app ships
#   scripts/build-xcframework.sh --test-support  # with FakeMachine, for XCTest
#
# Needs a Mac with Xcode, and Rust with both iOS targets (mise.toml).
set -euo pipefail

cd "$(dirname "$0")/.."

features=()
profile_args=(--release)
profile_dir=release
targets=(aarch64-apple-ios aarch64-apple-ios-sim)
case "${1:-}" in
  "") ;;
  --test-support)
    # Test builds run only in the Simulator and never ship: skip the device
    # slice and fat LTO so CI and local test runs build in a fraction of the
    # release build's time.
    features=(--features test-support)
    profile_args=(--config profile.dev.debug=0)
    profile_dir=debug
    targets=(aarch64-apple-ios-sim)
    ;;
  *)
    echo "usage: $0 [--test-support]" >&2
    exit 2
    ;;
esac

lib=librho_mobile_core.a
package=apple/RhoMobileCore
framework=$package/RhoMobileCore.xcframework
generated=target/uniffi-swift

# The iOS SDK's minimum, as the app's deployment target says.
export IPHONEOS_DEPLOYMENT_TARGET=26.0

# A static library alone, not beside the rlib the Rust tests link: with
# both, cargo can't run LTO and leaves bitcode in every object instead
# (409 MB of XCFramework against the size below).
for target in "${targets[@]}"; do
  cargo rustc --locked ${profile_args[@]+"${profile_args[@]}"} -p rho-mobile-core --lib --crate-type staticlib \
    --target "$target" ${features[@]+"${features[@]}"}
done

# The bindings, from the first built library: UniFFI reads them from the
# metadata the library carries, which is the same for both targets.
rm -rf "$generated"
cargo run --locked --quiet -p uniffi-bindgen-swift -- \
  "target/${targets[0]}/$profile_dir/$lib" "$generated" \
  --swift-sources --headers --modulemap \
  --module-name RhoMobileCoreFFI --modulemap-filename module.modulemap
# Not `--xcframework`, whose `framework module` fits a framework bundle:
# this XCFramework holds static libraries, whose headers Xcode reads as a
# plain module.

headers=$generated/headers
rm -rf "$headers"
mkdir -p "$headers"
cp "$generated"/*.h "$generated/module.modulemap" "$headers/"

xcframework_args=()
for target in "${targets[@]}"; do
  xcframework_args+=(-library "target/$target/$profile_dir/$lib" -headers "$headers")
done

rm -rf "$framework"
xcodebuild -create-xcframework "${xcframework_args[@]}" -output "$framework" > /dev/null

mkdir -p "$package/Sources/RhoMobileCore"
cp "$generated/RhoMobileCore.swift" "$package/Sources/RhoMobileCore/"

echo "$framework: $(du -sh "$framework" | cut -f1)"
for target in "${targets[@]}"; do
  echo "  $target: $(du -h "target/$target/$profile_dir/$lib" | cut -f1)"
done
