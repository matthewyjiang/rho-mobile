# rho-mobile

The iPhone app for [rho](https://github.com/matthewyjiang/rho): follow your rho sessions from your phone, see which need you, read their transcripts as they stream, send prompts, and answer approvals and questions. It reaches each machine through its daemon's WebSocket bridge (`rho daemon serve --http`).

The app is SwiftUI on a shared Rust core, so an Android app in Jetpack Compose can follow on the same core. It's early: this repository holds the core alone so far.

- `crates/rho-mobile-core`: the app's Rust core, a `Client` over [rho-ui](https://github.com/matthewyjiang/rho-ui)'s `rho-ui-core`, built with the bridge transport alone.

## Development

Install Rust at the version `mise.toml` pins, with the iOS targets (`mise install`; `rust-toolchain.toml` says the same for rustup alone). Then:

```bash
cargo test                                                 # against rho-ui-core's fake daemon and bridge
cargo build -p rho-mobile-core --target aarch64-apple-ios     # an iPhone, on a Mac with Xcode
cargo build -p rho-mobile-core --target aarch64-apple-ios-sim # the Simulator
```

`rho-ui-core` tracks a rho-ui branch, not a rev: `Cargo.lock` records the commit built, and `scripts/track-rho-ui.sh` moves it to the branch's latest. CI runs that script first, on every push and once a day, so an upstream break shows at once; a local build uses the committed lock until you run it.
The `[patch.crates-io]` for rho-protocol follows rho-ui's at that commit, and disappears when rho-ui has none.

[AGENTS.md](AGENTS.md) has the rules for changes.
