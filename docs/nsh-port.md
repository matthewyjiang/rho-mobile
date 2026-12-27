# Porting the app to Native Shell

A brief for the lead of the port. The goal is one Rust app for iPhone and Android on [Native Shell](https://nsh.dev) (NSH), designed for the hand in Rho’s style, in place of the SwiftUI app and the Android app that has no screens yet.

**Milestone 1 is a gate.** Do only that milestone, then stop until Matt has used the build on his iPhone and said to go on.

## Why

- One codebase for both phones.
- Keep Rho's colors, type and icons. Choose layout, navigation, controls and density for a phone, not to match a desktop screenshot.
- Matt's Mac is unstable, so daily work can't depend on it. NSH draws on Linux, so screens can be built and reviewed there. TestFlight gets the build onto his iPhone.

## What the spike showed

The spike is in `nsh/`: the transcript screen in Rust, with rho-ui's colors. It uses `rho-mobile-core` as an ordinary crate, without UniFFI, and replays a session recorded from a real daemon through the core's client.

| Question | Result |
| --- | --- |
| Does it look like the desktop app? | Yes, side by side on Linux, in dark. Light was drawn too, but not compared |
| Does the core link into an NSH app? | On Linux, yes. iOS and Android are untested |
| How long from a small Rust edit to a new screenshot? | 6 to 7 s, nearly 4 s of it the test opening the app and taking the picture |
| How long is a first build and test run? | 8 min 43 s, with 8 build jobs |

A Rust edit restarts the app and loses its state. TSX screens would reload in place, but would need a bridge to the core. The spike's edit loop is fast enough to stay in Rust.

## Trying the recorded sessions

Tap the title to switch between the short recording and 120 synthetic turns. The build host replays both through the core. The phone displays the saved rows, not a live daemon. Tap a work summary to inspect the steps. Only user messages, work and replies are drawn.

Return adds a line. The arrow sends, or steers while the local stand-in is running. Clear the draft to show Stop during a turn. The Android emulator exercises scrolling, the keyboard and sending. Matt still needs to judge scrolling, the keyboard, text selection, VoiceOver and larger text on iPhone.

To take the pictures again:

```bash
cd nsh && mise exec -- nsh test --target linux --headless   # writes nsh/shots
```

This needs `libgtk-4-dev`.

## Milestone 1: the transcript on Matt's iPhone

Check the port on Linux. With Matt's approval, deliver the build through TestFlight from protected `main`.

It includes:

1. A Linux link check of the iPhone app before a Mac starts. GitHub Macs are for TestFlight and releases only.
2. The transcript, replaying the recorded session, plus a second, long one for judging scrolling.
3. A composer that works: typing, several lines, sending, and the keyboard opening and closing.
4. The existing notification extension in the package, and one Keychain round trip that uses the app's current access groups.
5. An Android emulator run of the same screens.

It passes when all of these hold:

- [ ] The core links and the app starts on an iPhone and on the Android emulator.
- [ ] Matt says scrolling, the keyboard and text selection feel right on his iPhone.
- [ ] A real push arrives and the extension decrypts it.
- [ ] The app reads a token that the SwiftUI app stored in the Keychain.
- [ ] The phone is recognizably Rho and feels designed for a phone, even where it differs from the desktop.

If scrolling or the keyboard feels wrong and NSH offers no fix, stop and report it. Don't build around it.

### Getting it onto the iPhone

After Matt approves the merge and the run, start TestFlight by hand on protected `main`. Matt installs from TestFlight, without a script or signing setup on his Mac.

Use `com.matthewyjiang.rho` for Keychain continuity. Tell Matt before installing: this replaces the SwiftUI app on his phone. Register the push token for production APNs, not the sandbox.

### Replaying on a phone

The spike's fake daemon binds a Unix socket. An iPhone container path can exceed the protocol's 103-byte limit, and an app can't fall back to `/tmp`. Android's `/data/local/tmp` is off limits too. `nsh/build.rs` runs the real client against that daemon on the build host and bundles its timelines. A phone opens them in memory. Subsequent turns are scripted for trying the composer, not a test of a live connection or paged history.

Before connecting over `wss://` on Android, initialize `rustls-platform-verifier` with the JVM and application context as `crates/rho-mobile-core/src/android.rs` does. Otherwise it panics.

### Ask Matt before

- Merging to `main`, even though a merge no longer uploads anything.
- Starting any TestFlight or macOS run.
- Changing signing secrets, or the rules for what may sign.

## After the gate

1. Move `nsh/`, with its own Cargo workspace and lockfile, into the [rho-ui](https://github.com/matthewyjiang/rho-ui) repository, so both apps share `rho-ui-core` and one source for colors and spacing. Read that repository's `CONTRIBUTING.md` first.
2. Build phones only on phone changes. Start TestFlight by hand or from a release, never on merge to `main`. Only that path gets signing secrets.
3. Before adding screens, set up a shared layer of UI components, a `DESIGN.md` and a list of the app's animations, as the `nsh` skill advises.
4. Port the remaining screens. `apple/Rho/Sources/Screens` is the list of what exists: pairing, sessions, starting a session, the transcript, input cards, surfaces, attachments, devices and bots.
5. Delete the SwiftUI app, the Android app and the UniFFI bindings once the new app covers them. Archive this repository.

Rho UI's desktop app stays on GPUI.

## Constraints

- Follow `AGENTS.md`, including: no help copy, no secrets in logs, and changes the core needs land in rho-ui first. Its SwiftUI rules don't apply to `nsh/`.
- `nsh/` is its own Cargo workspace. Its `Cargo.lock` must lock rho-ui's crates where the root one does. It drifted once in the spike, and copying the root lock over it fixed that.
- `nsh/theme.json` is generated from rho-ui's theme by `nsh/theme.py`. Don't edit it by hand.
- The notification extension stays in Swift. Extensions have a memory limit of about 24 MB, too little for the Rust core.
- Only the build host needs `test-support` for replay, not the phone.
- `mise.toml` installs NSH's Linux release only.

## Risks

- NSH is young: its repository dates from October 2026, and it was at 0.11.1 for the spike. Pin its version, and update on purpose.
- The installer for the NSH agent skills reported a medium Snyk risk with one issue for `nsh`. Nobody has looked into it.
- Work on the SwiftUI app is still landing. Agree with Matt what goes on there during the port.
