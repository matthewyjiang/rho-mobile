# rho-mobile

The iPhone app for [rho](https://github.com/matthewyjiang/rho). Follow your rho sessions from your phone and step in when one needs you.

- See the sessions on all your machines in one list, and which of them need you.
- Read transcripts as they stream.
- Send prompts with images and text files, steer a running turn, or stop it.
- Answer approvals, plans, questions, and requests for secrets.
- Start sessions and leads in a machine's projects.
- Get a push notification when a session needs you.

The app is SwiftUI on a shared Rust core. It's early. The Android app on the same core has no screens yet. It will be Jetpack Compose.

## Connect a machine

The app reaches each machine through its rho daemon's WebSocket bridge. On the machine, run:

```bash
rho machines pair
```

Scan the QR code it prints with the app, or paste the pairing string. It works once, for 10 minutes. The app keeps the machine's token in the Keychain.

rho's docs cover [pairing devices](https://github.com/matthewyjiang/rho/blob/main/docs/mesh.md#devices), [the bridge](https://github.com/matthewyjiang/rho/blob/main/docs/bridge.md), and [push notifications](https://github.com/matthewyjiang/rho/blob/main/docs/push.md), which need an APNs key on the machine.

## Repository layout

| Path | Contents |
| --- | --- |
| `crates/rho-mobile-core` | The Rust core: a `Client` over [rho-ui](https://github.com/matthewyjiang/rho-ui)'s `rho-ui-core`, bound to Swift and Kotlin with [UniFFI](https://mozilla.github.io/uniffi-rs/) |
| `apple/project.yml` | The source of the Xcode project `apple/Rho.xcodeproj`, which [XcodeGen](https://github.com/yonaskolb/XcodeGen) generates |
| `apple/Rho/Sources/Screens` | The app's screens |
| `apple/Rho/Sources/Mockups` | Fixture data for every screen state |
| `apple/RhoMobileCore` | The Swift package around the core. `scripts/build-xcframework.sh` writes its XCFramework and bindings, which aren't checked in |
| `android/app` | The Android app |
| `android/core` | The Gradle library around the core. `scripts/build-android.sh` writes its library and Kotlin bindings, which aren't checked in |

## Build and test the core

Install the pinned Rust version and its iOS targets with `mise install`, or let rustup read `rust-toolchain.toml`. The tests run on Linux or a Mac, against `rho-ui-core`'s fake daemon and bridge:

```bash
cargo test --locked
```

The iOS targets need a Mac with Xcode:

```bash
cargo build -p rho-mobile-core --target aarch64-apple-ios      # iPhone
cargo build -p rho-mobile-core --target aarch64-apple-ios-sim  # Simulator
```

## Build and run the app

You need a Mac with Xcode 27.

1. Build the core with `scripts/build-xcframework.sh`.
2. To run on an iPhone, copy `apple/Local.xcconfig.example` to `apple/Local.xcconfig` and set your team there. Don't use Xcode's Signing pane, which writes the team into the project.
3. Open `apple/Rho.xcodeproj` and run the `Rho` scheme.

After you edit `apple/project.yml`, regenerate the project and commit both:

```bash
xcodegen generate --spec apple/project.yml
```

### Test the app

```bash
scripts/build-xcframework.sh --test-support   # adds the fake machine the tests start
xcodebuild test -project apple/Rho.xcodeproj -scheme Rho \
  -destination 'platform=iOS Simulator,name=iPhone 17' -test-timeouts-enabled YES
```

The `Rho` scheme runs `RhoTests`, which drives the core through its Swift bindings, and `RhoScreenTests`, which renders every screen state inside the app. The `RhoUITests` scheme drives the ordinary app, which pairs with a fake daemon and connects to it over a real socket.

CI on a pull request doesn't build or test the iPhone app, so run the `Rho` scheme on a Mac first. The TestFlight workflow, started by hand, runs it on iOS 26.5 before each upload, so broken Swift on `main` shows up only then. No workflow runs `RhoUITests`, or any test on iOS 27.

A Release build refuses a core built with `--test-support`. Run `scripts/build-xcframework.sh` again without the flag before you make one.

### Preview screens

Launch a Debug build with `-mockup all` to browse every screen state on fixture data, or with `-mockup <name>` to open one. Xcode previews show them too.

A pull request that changes a screen includes screenshots. These scripts shoot each state in light and dark, at the default and an accessibility text size, in the iOS 26.5 Simulator:

```bash
scripts/shoot-mockups.sh <out dir> [name-prefix ...]
scripts/contact-sheet.py <sheet.png> <shot.png> ...   # lay shots side by side (needs Pillow)
```

## Build and test the Android app

You need JDK 21, and `ANDROID_HOME` set to an SDK that holds the NDK version `scripts/build-android.sh` names. Debug builds take the core with the fake machine, and release builds take it without:

```bash
scripts/build-android.sh --test-support                    # the core for debug builds
android/gradlew -p android :app:installDebug               # to a phone or a running emulator
android/gradlew -p android :app:emulatorDebugAndroidTest   # the tests, on an emulator Gradle downloads
scripts/build-android.sh                                   # the core for release builds
```

Set `ABIS=arm64-v8a` or `ABIS=x86_64` to build the core for one ABI.

CI keeps the release app as `rho.apk` under Artifacts on each run's page. Each build has a throwaway signing key, so uninstall the previous one first with `adb uninstall com.matthewyjiang.rho`.

## Update rho-ui

`rho-ui-core` tracks rho-ui's `main` branch, and `Cargo.lock` records the commit that every build uses. A change in rho-ui therefore never breaks an unrelated pull request.

The Track rho-ui workflow runs `scripts/track-rho-ui.sh` once a day. When the lock moves, it opens or updates one pull request from `chore/track-rho-ui` and runs CI on it. CI there doesn't build the iPhone app, so build and test it on a Mac before merging. If the move breaks the build, push the fix onto that branch. To run the workflow now:

```bash
gh workflow run track-rho-ui.yml
```

The script also copies rho-ui's `[patch.crates-io]` entries and locked versions for the rho crates that `rho-ui-core` uses. Don't edit those by hand.

## TestFlight

[TestFlight releases](docs/testflight.md) covers signing setup, uploads, and testers.

## Contributing

[AGENTS.md](AGENTS.md) has the rules for changes and the checks to run before a pull request.

## License

[MIT](LICENSE)
