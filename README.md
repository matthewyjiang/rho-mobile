# rho-mobile

The iPhone app for [rho](https://github.com/matthewyjiang/rho): follow your rho sessions from your phone, see which need you, read their transcripts as they stream, send prompts, and answer approvals and questions. It reaches each machine through its daemon's WebSocket bridge (`rho daemon serve --http`).

The app is SwiftUI on a shared Rust core, so an Android app in Jetpack Compose can follow on the same core. It's early: the app pairs with a machine by its pairing string, keeps the token in the Keychain, shows each machine's connection live, lists the sessions across machines, streams a session's transcript, sends prompts, steers and stops, and answers approvals, plans, questions and secrets.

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

`rho-ui-core` tracks a rho-ui branch, not a rev: `Cargo.lock` records the commit built, and `scripts/track-rho-ui.sh` moves it to the branch's latest. CI runs that script first, on every pull request, every push to `main`, once a day, and when run by hand, so an upstream break shows at once; a local build uses the committed lock until you run it.
The `[patch.crates-io]` for rho-protocol follows rho-ui's at that commit, and disappears when rho-ui has none.

The app, on a Mac with Xcode 27:

```bash
scripts/build-xcframework.sh                 # the core for an iPhone and the Simulator, release
scripts/build-xcframework.sh --test-support  # the same, with the fake machine the tests start
xcodebuild test -project apple/Rho.xcodeproj -scheme Rho \
  -destination 'platform=iOS Simulator,name=iPhone 17' -test-timeouts-enabled YES
xcodegen generate --spec apple/project.yml   # after editing project.yml
```

For an iPhone, copy `apple/Local.xcconfig.example` to `apple/Local.xcconfig` (git ignores it) and set your team there, not in Xcode's Signing pane, which writes it into the project; then run `scripts/build-xcframework.sh`, without `--test-support`, which a Release build refuses, before building to the device.

The tests are the XCTest `RhoTests`, which drives the core through its Swift bindings, and the UI tests `RhoUITests`, which drive the ordinary app: the test runner starts rho-ui-core's fake daemon behind its fake bridge on 127.0.0.1, and the app pairs with it and connects over a real socket. They pair, open a session from the list, send a prompt and watch its reply stream in, go to the background and back, answer an approval (Allow once, and Deny with a reason), a plan with feedback and a questionnaire, see a request answered elsewhere go, list a lead with the sessions it started in its card, and snooze, restore, pin and settle a session from its row.

The screens are in `apple/Rho/Sources/Screens`. Launched with `-mockup all`, a Debug build opens to a catalog of their states on fixture data (`apple/Rho/Sources/Mockups`), which Xcode previews too; `-mockup <name>` opens one. A pull request that changes a screen shows it in screenshots: to shoot every state in light and dark, at the default and an accessibility text size, in the iOS 26.5 Simulator:

```bash
scripts/shoot-mockups.sh <out dir> [name-prefix ...]
scripts/contact-sheet.py <sheet.png> <shot.png> ...   # lay shots side by side (Pillow)
```

[AGENTS.md](AGENTS.md) has the rules for changes.
