# rho-mobile

The iPhone app for [rho](https://github.com/matthewyjiang/rho): follow your rho sessions from your phone, see which need you, read their transcripts as they stream, send prompts with images and files, answer approvals and questions, and start sessions and leads. It reaches each machine through its daemon's WebSocket bridge (`rho daemon serve --http`).

The app is SwiftUI on a shared Rust core, so an Android app in Jetpack Compose can follow on the same core. It's early: the app pairs with a machine by its pairing string, keeps the token in the Keychain, shows each machine's connection live, lists the sessions across machines, streams a session's transcript, sends prompts and steers with image attachments and text files, stops, answers approvals, plans, questions and secrets, and starts a session or a lead in a project of a machine, as the desktop does.

- `crates/rho-mobile-core`: the app's Rust core, a `Client` over [rho-ui](https://github.com/matthewyjiang/rho-ui)'s `rho-ui-core`, built with the bridge transport alone, and bound to Swift with [UniFFI](https://mozilla.github.io/uniffi-rs/).
- `apple/RhoMobileCore`: a Swift package around the core's XCFramework and bindings, which `scripts/build-xcframework.sh` writes.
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

## TestFlight

Every push to `main` goes to TestFlight (`.github/workflows/testflight.yml`), after any upload still in flight (a push waiting behind one gives way to a newer push), as does a run by hand on any branch (Actions, TestFlight, Run workflow). The runner builds the core and archives the app, and Xcode signs it in the cloud with an App Store Connect API key and uploads it; no certificate or profile is kept anywhere. The build number is the workflow's run number and attempt (`12.1`), and the build's What to Test is its commit's subject. Every build goes to internal testers; the external group gets one only when asked (below). A pull request that touches the app archives it unsigned, checks what App Store validation looks for (`scripts/check-archive.sh`, including the privacy manifest against the APIs the binary calls), and uploads nothing.

It needs four repository secrets (Settings, Secrets and variables, Actions); until they're set, a push skips the upload with a notice:

| Secret | Value |
| --- | --- |
| `ASC_KEY_ID` | The API key's Key ID |
| `ASC_ISSUER_ID` | The Issuer ID above the keys list |
| `ASC_KEY_P8` | The downloaded `AuthKey_<id>.p8`: its text, or its base64 |
| `DEVELOPMENT_TEAM` | The team ID, in Membership details on developer.apple.com |

Once, by hand:

1. In Certificates, Identifiers & Profiles, check that Identifiers lists `com.matthewyjiang.rho`, and register it (an explicit App ID) if not.
2. In App Store Connect, add the app (Apps, +, New App): iOS, a name of your choosing (the App Store's names are unique; the home screen still says rho), English (U.S.), the bundle ID above, any SKU.
3. In Users and Access, Integrations, App Store Connect API, generate a team key with Admin access, which cloud signing needs, and download its `.p8` (only once). Set the secrets, e.g. `gh secret set ASC_KEY_P8 < AuthKey_<id>.p8`.
4. In the app's TestFlight tab, fill in Test Information, then add testers. People on the team: an internal group with automatic distribution gets every build. Anyone else: make an external group (invite by email or turn on its public link) and set the repository variable `TESTFLIGHT_GROUP` to its name (`gh variable set TESTFLIGHT_GROUP --body <name>`).

The external group gets a build when you ask for one, with a run by hand:

```bash
gh workflow run testflight.yml -f testers=true   # the latest main, to the group too
```

After that first one, `main` also sends it the first build of each new version: bump `MARKETING_VERSION` in `apple/project.yml` (and regenerate the project). A build for the group is added to it and sent to beta review, which takes about a day for a version's first build and is usually immediate after that. Its What to Test lists the commits since the last build the group got, which a `testflight/<version>-<build>` tag on `main` marks.

To prove a branch's signing without spending a TestFlight build, as a new target, bundle ID or entitlement needs, run it by hand with `upload` off. It archives and signs in the cloud as an upload does, making any profile the build needs, but exports the `.ipa` instead of uploading it, so it uploads no build and hands nothing to testers. The run's summary lists each bundle it signed (the app and its extensions): the bundle ID and versions, the signing certificate and the entitlements, with the team ID shown as `TEAM`. It proves the signing, not everything App Store Connect checks on upload.

```bash
gh workflow run testflight.yml --ref <branch> -f upload=false
```

[AGENTS.md](AGENTS.md) has the rules for changes.
