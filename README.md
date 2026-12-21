# rho-mobile

The iPhone app, and the start of an Android one, for [rho](https://github.com/matthewyjiang/rho): follow your rho sessions from your phone, see which need you, read their transcripts as they stream, send prompts with images and files, answer approvals and questions, and start sessions and leads. It reaches each machine through its daemon's WebSocket bridge (`rho daemon serve --http`).

The iPhone app is SwiftUI on a shared Rust core. The Android app, to be Jetpack Compose on the same core, has no screens yet. It's early: the app pairs with a machine by its pairing string, keeps the token in the Keychain, shows each machine's connection live, lists the sessions across machines, streams a session's transcript, sends prompts and steers with image attachments and text files, stops, answers approvals, plans, questions and secrets, and starts a session or a lead in a project of a machine, as the desktop does.

- `crates/rho-mobile-core`: the app's Rust core, a `Client` over [rho-ui](https://github.com/matthewyjiang/rho-ui)'s `rho-ui-core`, built with the bridge transport alone, and bound to Swift and Kotlin with [UniFFI](https://mozilla.github.io/uniffi-rs/).
- `apple/RhoMobileCore`: a Swift package around the core's XCFramework and bindings, which `scripts/build-xcframework.sh` writes.
- `android`: the Android app's Gradle project. `android/core` wraps the core's library and bindings, which `scripts/build-android.sh` writes, and `android/app` is the app.
- `apple/Rho.xcodeproj`: the app, `rho`, generated from `apple/project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Development

Install Rust at the version `mise.toml` pins, with the iOS targets (`mise install`; `rust-toolchain.toml` says the same for rustup alone). Then:

```bash
cargo test                                                 # against rho-ui-core's fake daemon and bridge
cargo build -p rho-mobile-core --target aarch64-apple-ios     # an iPhone, on a Mac with Xcode
cargo build -p rho-mobile-core --target aarch64-apple-ios-sim # the Simulator
```

`rho-ui-core` tracks a rho-ui branch, not a rev: `Cargo.lock` records the commit built, and `scripts/track-rho-ui.sh` moves it to the branch's latest. Every build, CI's too, builds the committed lock, so a change in rho-ui never breaks an unrelated pull request. Once a day, and when run by hand (`gh workflow run track-rho-ui.yml`), the Track rho-ui workflow runs the script and, when the lock moves, opens or updates one pull request from `chore/track-rho-ui`, titled with the rho-ui commit, and runs CI on it. A move that breaks the build turns that pull request red; push the adaptation onto its branch, where a later move goes on top of it.
rho's crates that rho-ui-core takes from crates.io (the script's `crates`) build as rho-ui builds them at that commit: the `[patch.crates-io]` for them follows rho-ui's, and disappears when rho-ui has none, and `Cargo.lock` holds the versions rho-ui's own `Cargo.lock` records.

The app, on a Mac with Xcode 27:

```bash
scripts/build-xcframework.sh                 # the core for an iPhone and the Simulator, release
scripts/build-xcframework.sh --test-support  # the same, with the fake machine the tests start
xcodebuild test -project apple/Rho.xcodeproj -scheme Rho \
  -destination 'platform=iOS Simulator,name=iPhone 17' -test-timeouts-enabled YES
xcodegen generate --spec apple/project.yml   # after editing project.yml
```

For an iPhone, copy `apple/Local.xcconfig.example` to `apple/Local.xcconfig` (git ignores it) and set your team there, not in Xcode's Signing pane, which writes it into the project; then run `scripts/build-xcframework.sh`, without `--test-support`, which a Release build refuses, before building to the device.

The tests are the XCTest `RhoTests`, which drives the core through its Swift bindings, and the UI tests `RhoUITests`, which drive the ordinary app: the test runner starts rho-ui-core's fake daemon behind its fake bridge on 127.0.0.1, and the app pairs with it and connects over a real socket. They pair, open a session from the list, send a prompt and watch its reply stream in, attach pasted images, remove one, send them and see one in the transcript, go to the background and back, answer an approval (Allow once, and Deny with a reason), a plan with feedback and a questionnaire, see a request answered elsewhere go, list a lead with the sessions it started in its card, open an orchestrator's agents and one of its workers from them, snooze, restore, pin and settle a session from its row, start a session in a project and a lead from the list's "+", and pair another device from the phone and revoke it, or revoke the phone itself. CI runs them in parallel on iPhone 17 simulators on iOS 26.5 and iOS 27.0.

The screens are in `apple/Rho/Sources/Screens`. Launched with `-mockup all`, a Debug build opens to a catalog of their states on fixture data (`apple/Rho/Sources/Mockups`), which Xcode previews too; `-mockup <name>` opens one. A pull request that changes a screen shows it in screenshots: to shoot every state in light and dark, at the default and an accessibility text size, in the iOS 26.5 Simulator:

```bash
scripts/shoot-mockups.sh <out dir> [name-prefix ...]
scripts/contact-sheet.py <sheet.png> <shot.png> ...   # lay shots side by side (Pillow)
```

The Android app, with JDK 21 and `ANDROID_HOME` set to an SDK that holds the NDK `scripts/build-android.sh` names:

```bash
scripts/build-android.sh --test-support                      # the core for debug builds, with the fake machine
android/gradlew -p android :app:installDebug                 # to a phone or a running emulator
android/gradlew -p android :app:emulatorDebugAndroidTest     # the tests, on an emulator Gradle downloads
scripts/build-android.sh                                     # the core for release builds, without the fake
```

Every CI run keeps the release app as `rho.apk`, on its page under Artifacts. Each is signed with a throwaway key, so uninstall the last one first (`adb uninstall com.matthewyjiang.rho`, then `adb install rho.apk`).

`ABIS=x86_64` or `ABIS=arm64-v8a` before the script builds one ABI alone. The tests run in the app's process with rho-ui-core's fake daemon and bridge: the app pairs by code, connects and lists the sessions, and Android refuses a `wss://` certificate no CA signed. An app calls `RhoCore.initialize` as it starts, as `RhoApplication` does; without it a `wss://` connection crashes.

## TestFlight

Pull requests archive unsigned, without signing secrets or a deployment environment. On the upstream repository, once enabled, every protected `main` push and default manual `main` run uploads for internal testers. The run number and attempt give the build number (`12.1`). The commit subject gives What to Test. No other branch can upload.

**Owner setup:** enforce reviewed changes to `main`, including workflows, without bypass. GitHub's `ref_protected` flag alone only indicates that a rule applies. Restrict the `ios-signing` environment to the `main` branch only (no PR refs, tags, other branches or extra deployment approval). Use disposable hosted runners. Both archive and tester jobs use this environment. Set the following secrets there only, never at repository or organization scope:

| Secret | Existing material |
| --- | --- |
| `IOS_ASC_KEY_ID`, `IOS_ASC_ISSUER_ID`, `IOS_ASC_KEY_P8` | App Store Connect team key with cloud signing and tester access; `.p8` text or base64 |
| `IOS_DEVELOPMENT_TEAM` | Team ID matching both App ID prefixes |
| `IOS_DEVELOPMENT_P12_BASE64`, `IOS_DEVELOPMENT_P12_PASSWORD` | Single-line base64 of a reusable Apple Development identity with private key, and its password |
| `IOS_APP_PROFILE_BASE64`, `IOS_NSE_PROFILE_BASE64` | Single-line base64 of Xcode-managed iOS development profiles for `com.matthewyjiang.rho` and `.notifications` respectively |

Both profiles must cover that identity, a registered device and each target's default and shared Keychain groups. The app needs push. Confirm matching distribution provisioning. Xcode archives Release offline with development APS, then exports one App Store IPA with automatic cloud signing. Provisioning updates are allowed only at export. Both bundles must pass signature, profile, ID and group checks, and the app must have production APS. Only then does [Xcode's `altool`](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) upload that same IPA with the team API key. The runner needs `altool` with `--api-key`, `--api-issuer` and `--wait`. Manual `main` runs with both `upload` and `testers` off validate without uploading. No signing files are published.

**Cutover:** before merging, confirm these protections, stage the environment and set repository variable `IOS_SIGNING_ENABLED=true`. Coordinate a trusted-writers-only window: drain existing releases, remove the old repository or organization `ASC_*` and `DEVELOPMENT_TEAM` secrets immediately before merging, and allow no other main pushes in between. Until removed, same-repository workflows could read those old secrets. The merge push runs the first protected upload; a failed check stops delivery. To halt releases, unset the variable, stop pending runs and disable environment access. Check App Store Connect before retrying an interrupted delivery. Restore only a reviewed protected workflow, never broad secrets or unchecked uploads.

In the app's TestFlight tab, fill in Test Information, then add testers. People on the team: an internal group with automatic distribution gets every build. Anyone else: make an external group (invite by email or turn on its public link) and set the repository variable `TESTFLIGHT_GROUP` to its name (`gh variable set TESTFLIGHT_GROUP --body <name>`).

The external group gets a build when you ask for one, with a run by hand:

```bash
gh workflow run testflight.yml -f testers=true   # the latest main, to the group too
```

After that first one, `main` also sends it the first build of each new version: bump `MARKETING_VERSION` in `apple/project.yml` (and regenerate the project). A build for the group is added to it and sent to beta review, which takes about a day for a version's first build and is usually immediate after that. Its What to Test lists the commits since the last build the group got, which a `testflight/<version>-<build>` tag on `main` marks.

[AGENTS.md](AGENTS.md) has the rules for changes.
