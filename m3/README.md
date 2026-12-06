# M3: the iPhone app's screens, for approval

Shot Dec 6, 2026 from rho-mobile `feat/m3-mockups`: SwiftUI views on fixture data (`apple/Rho/Sources/Screens`, `Mockups`), in the iOS 26.5 Simulator on an iPhone 17. Re-shoot with `scripts/shoot-mockups.sh <dir>`.

Each state is shot four ways: `-light`, `-dark`, `-light-ax`, `-dark-ax`. The `-ax` shots use Dynamic Type's accessibility-large size (AX2); the rest use the default size (Large). One contact sheet per screen group: `sheet-NN-*.png`.

## Choices for you

| # | Choice | Shots | Recommendation |
|---|---|---|---|
| A | **Needs you: a section of the list, or its own tab** | `03-list-section` vs `03-list-tab`, `03-list-tab-needs-you` | **Section.** One list holds everything and the back button already counts who needs you. A tab bar spends a bottom bar on three destinations and shows Needs-you rows in two places. |
| B | **Machines: a filter on one list, or a level above it** | `03-list-section-filtered` (filter menu, top right) vs `03-list-above`, `03-list-above-machine` | **Filter.** Needs-you crosses machines, and with two or three machines a level above adds a tap before every session. The filter narrows the one list when you want it to. |
| C | Back button's count: a chip beside the system back button (`! 3`), which keeps the native back and swipe-back | `04-*`, `05-*` | Keep it this way, rather than replacing the back button with a custom one. |
| D | Questions: a card in the session (Decline / Answer) that opens a form sheet | `06-questions-card`, then `-single`, `-multi` | Keep: the sheet has room for long choices and the keyboard; the card stays above the composer like an approval. |
| E | The notification permission prompt: asked the first time you turn on a machine's Notifications toggle, not at launch or after pairing | `08-permission` | Keep: iOS asks once, so ask when the answer is obviously yes. |
| F | Lock screen: the opened notification shows session title, machine and question; when the extension can't open it, the clear alert shows "workstation / Needs you" | `08-lock-screen`, `08-lock-screen-sealed` | Keep, per docs/push.md. |

## The shots

### 1. Pair (sheet, from "Pair a machine" or Machines' +)
- `01-pair-empty`: the QR scanner and the paste field; Pair is off until there's a code. The Simulator has no camera, so a viewfinder frame stands in for the live feed (`DataScannerViewController` on a phone).
- `01-pair-pasted`: a `rho_pair_2_` string pasted (paste button, or typed).
- `01-pair-used`: the one-line error for a used or unknown code (the bridge's 403).
- `01-pair-expired`: the one-line error for an expired code (410).

### 2. Machines (from the list's machine button)
- `02-machines`: the paired machines, each with its state dot and host.
- `02-machines-states`: every connection state: connected, reconnecting, connecting, and `ConnectionFailure`'s cases: refused token, newer daemon, older daemon, `ws://` on an untrusted network, and a network failure.
- `02-machine`: one machine: address, status, Notifications, Devices, Remove.
- `02-machine-refused`: the same with the bridge refusing the token.

### 3. Session list
- `03-list-section`: **variant A1/B1.** Sections Needs you, Working, Recent; each row is the project badge, project, machine, and status (the "!" for Needs you, a spinner for working, the age otherwise), then the title.
- `03-list-section-filtered`: **B1** with the machine filter set to workstation.
- `03-list-tab`, `03-list-tab-needs-you`: **variant A2**, Needs you as a tab with a badge.
- `03-list-above`, `03-list-above-machine`: **variant B2**, the machines first (with a Needs-you row across them), then one machine's sessions, whose (i) opens the machine's settings.
- `03-list-empty`: no sessions. `03-list-no-machines`: nothing paired yet, with Pair a machine.
- `03-list-offline`: one machine reconnecting, the other failed, one line each above the list.

### 4. Session
- `04-session-streaming`: a turn running: user message, thought and tool rows folded to one line (tap to open), agent text with code, the turn line ("Working"), the composer as Steer with Stop.
- `04-session-steer`: steering while it runs: keyboard up, Stop and Send.
- `04-session-done`: the turn finished; the composer is back to "Ask Rho to do something".
- `04-session-keyboard`: typing a new prompt with the keyboard up.

### 5. Approval
- `05-approval`: the card above the composer: Allow once, Allow for this session, then Reason to deny and Deny, as on the desktop. At AX sizes the buttons stack.
- `05-approval-deny-reason`: a reason typed before Deny.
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
- `09-resume-caught-up`: reattached; the missed tail is in and the turn has finished.

## Not in the core yet

The screens read `SessionRow`, `Transcript`, `InputPrompt`, `ConnectionState` and `ConnectionFailure` from rho-mobile-core as they are. Four things they show have no core API yet and are mirrored in `Screens/Pending.swift` for M4: a machine's label, the device list, a minted pairing code, and the reasons a redeem fails.
