# AGENTS.md

rho-mobile is the iPhone and Android app for rho on a shared Rust core, `crates/rho-mobile-core`: SwiftUI in `apple`, and in `android` a bare app so far, whose screens will be Jetpack Compose.

## NSH

Load `nsh` and `nsh-design-guides` only for changes to `nsh/` (currently the phone app, Rust only), not for SwiftUI, `android/`, or Rho UI on desktop or web.

To refresh the skills, run `npx skills update -p` in a clean checkout and review the upstream changes. Keep `skills-lock.json` as the installer wrote it. Before committing, put the two `description:` lines from `HEAD` back in `.agents/skills/{nsh,nsh-design-guides}/SKILL.md`. These local edits make `skills check -p` report both skills as modified; check the upstream copies before restoring the descriptions.

## Rules

- `rho-mobile-core` talks to rho only through `rho-ui-core`, from [rho-ui](https://github.com/matthewyjiang/rho-ui), built with `default-features = false`: the bridge transport alone, with the token the app hands in. Never depend on `rho-protocol` for anything `rho-ui-core` already does, nor on `rho-sdk`.
- `rho-ui-core` comes from git, tracking rho-ui's `main` branch; `Cargo.lock` records the commit built, and every build, CI's too, builds that committed lock. `scripts/track-rho-ui.sh` moves the lock to `main`'s latest and builds rho's crates that rho-ui-core takes from crates.io (the script's `crates`) as rho-ui does at that commit: its `[patch.crates-io]` for them mirrored, ours removed when rho-ui has none, and each locked where rho-ui's own `Cargo.lock` locks it. Never edit that patch, or those lock entries, by hand. Run the script only in the track pull request, from `chore/track-rho-ui` (the Track rho-ui workflow opens it daily, and the adaptation a move needs lands there), or in a change that needs a newer rho-ui. A change rho-mobile needs still lands in rho-ui first, with its tests; take it here by running the script. Don't copy or fork its code here: say what is missing, so it can be added there.
- Rust is the version `mise.toml` pins, and `rust-toolchain.toml` says the same for a build outside mise: change both together, and keep them on rho-ui's version.
- Lints are set once in the root `Cargo.toml` (`[workspace.lints]`, rho-ui's set) and `clippy.toml`. Fix a lint rather than silencing it; where one is wrong for an item, use `#[expect(clippy::name, reason = "...")]` on it.
- The core's public API is what the app binds to: owned types, `Send + Sync`, plain enums and structs that map to records, and objects behind `Arc`. UniFFI binds it with proc macros (no UDL), on the types themselves: change the core's API when something doesn't map, rather than wrap it twice.
- The Xcode project is generated: edit `apple/project.yml`, run `xcodegen generate --spec apple/project.yml`, and commit both. The XCFramework, the generated Swift, and what `scripts/build-android.sh` writes aren't checked in.
- A Kotlin error is an exception, so a field of one can't be called `message`: rename it for Kotlin in `crates/rho-mobile-core/uniffi.toml`.
- `test-support` is for tests alone (Rust's, the app's XCTest through `scripts/build-xcframework.sh --test-support`, and Android's debug builds through `scripts/build-android.sh --test-support`); no build the app ships turns it on.
- Logs and errors never carry a bridge token or a secret an input asks for.
- UI: show no help copy (no explanatory sentences, tips or empty-state prose). Layout lengths are `apple/Rho/Sources/Design.swift` tokens named by the relationship they express, scaled with text unless they are fixed physical geometry; use SwiftUI's native default first rather than tokenize what it already means. A raw layout number needs `// layout: <why>` on it. Build a new or changed screen directly in SwiftUI, with fixture states for it in `apple/Rho/Sources/Mockups`, and show it in its pull request through screenshots (`scripts/shoot-mockups.sh`, then `scripts/contact-sheet.py`): the user reviews it there. `gh` can't upload images, so push the contact sheets to a `screenshots/<branch>` branch and link them from the body.
- Don't commit probes: measurement tests, timing scripts, one-off checks. Put the numbers they give in the comment or commit message that needs them.

## Commits

Conventional commits, as rho and rho-ui write them: `feat(core): …`, `fix(client): …`, `ci: …`, `docs: …`, in the imperative, saying what changes for the user or the app.

## Before you hand back

Only the TestFlight workflow starts macOS runners, by hand and from `main`; don't start one anywhere else. A merge uploads nothing. No check on a pull request or on `main` compiles the Swift, so a broken app shows up only at the next TestFlight run. Run the Mac commands here on a Mac, or say in the pull request that you didn't.

```bash
cargo fmt --all
cargo clippy --locked --all-targets -- -D warnings   # on the committed lock, as CI builds it
cargo test --locked
cargo build -p rho-mobile-core --target aarch64-apple-ios   # on a Mac
scripts/check-layout-literals.py --self-test && scripts/check-layout-literals.py
scripts/build-xcframework.sh --test-support && xcodebuild test -project apple/Rho.xcodeproj \
  -scheme Rho -destination 'platform=iOS Simulator,name=iPhone 17' -test-timeouts-enabled YES   # after a change the app sees
scripts/build-android.sh --test-support && android/gradlew -p android :app:emulatorDebugAndroidTest   # the same, for Android
```

Send build and test output to a temp file and read only the parts you need.
