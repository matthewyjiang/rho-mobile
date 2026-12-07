# M3: the iPhone app's screens

Shot Dec 6, 2026 from rho-mobile `feat/m3-mockups`: SwiftUI views on fixture data (`apple/Rho/Sources/Screens`, `Mockups`), in the iOS 26.5 Simulator on an iPhone 17. Re-shoot with `scripts/shoot-mockups.sh <dir>`.

Each state is shot four ways: `-light`, `-dark`, `-light-ax`, `-dark-ax`. The `-ax` shots use Dynamic Type's accessibility-large size (AX2); the rest use the default size (Large). One contact sheet per screen group: `sheet-NN-*.png`.

## Decided (Dec 6)

| # | Choice | Picked |
|---|---|---|
| A | Needs you | **A section of the one list** (the tab variant is gone from the app and the shots) |
| B | Machines | **A filter on the one list** (the level-above variant is gone) |
| C | Back button's count | A chip beside the system back button (`! 3`), keeping the native back and swipe-back |
| D | Questions | A card in the session (Decline / Answer) that opens a form sheet |
| E | Notification permission | Asked the first time a machine's Notifications toggle is turned on |
| F | Lock screen | The decrypted title, else "machine / Needs you" |

## Approval card (screen 5), picked Dec 7

All screens are approved. The approval card's answers are one per row at full width, in one button style and size, with nothing cut short at any text size. Deny is red, as the destructive choice. The user picked layout (a): the card shows three buttons (Allow once, Allow for this session, Deny), and tapping Deny opens the reason field, focused, with Cancel and a red Deny that sends it. Layout (b), the reason always shown, is gone.

Since the approval, a card's title shows as written, backticks and all, as the desktop shows it: the title quotes the command or tool to approve, and Markdown in it could hide part of what runs.

A plan approval uses the same card (`05-plan`). Its feedback goes with any answer, so the field sits above the answers. The first answer is the prominent one, as on the desktop, and Keep planning isn't red. At AX2 a long plan is cut short for lack of room; a plan needs its own design, likely a sheet like the questions form.

## Since the first round

- **Tool calls fold as on the desktop** (`04-*`): each run of tool calls and thoughts between messages is one row, its summary line from rho-ui-core ("Read 1 file and searched code 1 time"). It opens to a line per step, and a step opens to its details (command, output, diff). While the turn runs, the folded row shows the newest step. Once the turn finishes, its working folds under "Worked for 39s", the reply below it. A turn the app didn't time says "Worked" (`09-resume-caught-up`).
- **Session header**: the system's inline title and subtitle, with a hard scroll edge, so the transcript no longer shows through behind the back button and count. A title longer than the bar still ends in "…": iOS's bar titles are one line.
- **Session list**: search sits under the title (`.navigationBarDrawer`) instead of floating over the last rows.

## The shots

### 1. Pair (sheet, from "Pair a machine" or Machines' +)
- `01-pair-empty`: the QR scanner and the paste field; Pair is off until there's a code. The Simulator has no camera, so a viewfinder frame stands in for the live feed (`DataScannerViewController` on a phone).
- `01-pair-pasted`: a `rho_pair_2_` string pasted (paste button, or typed).
- `01-pair-used`: the one-line error for a used or unknown code (the bridge's 403).
- `01-pair-expired`: the one-line error for an expired code (410).

### 2. Machines (from the list's machine button)
- `02-machines`: the paired machines, each with its state dot and host.
- `02-machines-states`: every connection state: connected, reconnecting, connecting, and `ConnectionFailure`'s cases: refused token, newer daemon, older daemon, `ws://` on an untrusted network, a certificate the OS refused (in the OS's words, as macOS gives them), and a network failure.
- `02-machine`: one machine: address, status, Notifications, Devices, Remove.
- `02-machine-refused`: the same with the bridge refusing the token.

### 3. Session list
- `03-list`: sections Needs you, Working, Recent; each row is the project badge, project, machine, and status (the "!" for Needs you, a spinner for working, the age otherwise), then the title.
- `03-list-filtered`: the machine filter (top right) set to workstation.
- `03-list-empty`: no sessions. `03-list-no-machines`: nothing paired yet, with Pair a machine.
- `03-list-offline`: one machine reconnecting, the other failed, one line each above the list.

### 4. Session
- `04-session-streaming`: an earlier turn folded under "Worked for 8.4s"; the running turn under "Working for 31s", its work rows folded to one line each, the last showing the step that runs now (`cargo test -p tally`); the composer as Steer with Stop.
- `04-session-steer`: steering while it runs: keyboard up, Stop and Send.
- `04-session-done`: the turn finished: its working folded under "Worked for 39s", the reply below; the composer is back to "Ask Rho to do something".
- `04-session-worked`: "Worked for 39s" opened: the turn's rows, each work row as its summary ("Made 2 edits and ran 1 command").
- `04-session-steps`: that work row opened: a line per step, with its facts (`+1 −1`, `+24`).
- `04-session-step`: a step opened: the `str_replace` diff.
- `04-session-keyboard`: typing a new prompt with the keyboard up.

### 5. Approval
- `05-approval`: the card above the composer: Allow once, Allow for this session, Deny.
- `05-approval-deny-reason`: Deny tapped: a reason typed, then Cancel or Deny.
- `05-plan`: a plan approval: Feedback, an Approve per mode, Keep planning.
- `05-secret`: a secret: where it goes, the agent's reason, the field, Decline and Send.
- The same card reached from a notification: `08-opened`.

### 6. Questions
- `06-questions-card`: the card in the session.
- `06-questions-single`: one question, its own-answer field, the suggestion picked.
- `06-questions-multi`: two questions, a single-choice and a multiple-choice.

### 7. Devices (Machines → machine → Devices)
- `07-devices`: this device, a connected Mac, an iPad last seen a week ago; Revoke on each but this one.
- `07-devices-revoke`: Revoke's confirmation.
- `07-pair-device`: Pair a device: the QR code, the string, Share and Copy (this device only, cleared when the code expires), and the time left of its 10 minutes.

### 8. Notifications (composed: iOS draws these, and the Simulator can't lock)
- `08-lock-screen`: the notification on the lock screen, after the extension opened its sealed title and question.
- `08-lock-screen-actions`: long-pressed: Allow once, Allow for this session, Deny. Each needs Face ID first (`.authenticationRequired`).
- `08-lock-screen-sealed`: what shows when it can't be opened: machine and "Needs you".
- `08-banner`: the same as a banner over the home screen.
- `08-opened`: tapping it opens that session, the approval card waiting.
- `08-permission`: where iOS asks (the real system prompt): the first time a machine's Notifications toggle is turned on.

### 9. Connection
- `09-session-reconnecting`: the connection dropped mid-session: one line at the top; Send is off until it's back.
- `09-session-failed`: it failed: the reason in one line.
- `09-resume-connecting`: back from the background, redialing.
- `09-resume-caught-up`: reattached; the missed tail is in and the turn has finished, while the app was away, so its header says "Worked" without a time.

## Not in the core yet

The screens read `SessionRow`, `InputPrompt`, `ConnectionState` and `ConnectionFailure` from rho-mobile-core as they are. What they show that has no core API yet is mirrored in Swift: in `Screens/Pending.swift` for M4, a machine's label, the device list, a minted pairing code, and the reasons a redeem fails; in `Screens/Timeline.swift` for M5, the transcript as rho-ui-core's `Timeline` rows and turns, with each work row's summary, in place of the core's flat `Transcript`.
