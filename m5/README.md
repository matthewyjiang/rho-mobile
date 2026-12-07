# M5 shots: the session list, a session, the composer, connection

Shot with `scripts/shoot-mockups.sh` in the iOS 26.5 Simulator on an iPhone 17, each state light and dark, at the default text size and AX2 (`-ax`). Images only, not for merging.

- `sheet-03-session-list.png`: the session list.
  - `03-list`, `03-list-filtered`, `03-list-offline`, `03-list-empty`, `03-list-no-machines`: as in #3; ages now count from the real clock in the app.
  - `03-list-stale` (new): the devbox's list didn't read, so its rows stand as last read, under one line: "Can't refresh: …" in rho's words.
- `sheet-04-session.png`: a session's transcript from the core's timeline records.
  - `04-session-attaching` (new): opened, before the attach's replay is in.
  - `04-session-streaming`: a running turn, "Working for 31s"; the newest work row shows the step that runs now.
  - `04-session-retrying` (new): the running turn waits on the provider: "Working for 31s · rate limited, retrying in 12s".
  - `04-session-done`, `04-session-worked`, `04-session-steps`, `04-session-step`: finished turns fold behind "Worked for 8.4s" / "Worked for 39s", and open to their rows, a work row's steps, and a step's details; search hits now mark their matches.
  - `04-session-deleted` (new): the session was deleted while open; its transcript stands, under one line.
- `sheet-04-composer.png`: the composer.
  - `04-session-steer`, `04-session-keyboard`: steering a running turn, and a prompt, with the keyboard up.
  - `04-session-sending` (new): the draft is on its way; a spinner takes Send's place until the turn began.
  - `04-session-send-failed` (new): the daemon refused it; the draft stays, with the reason above it.
  - At AX2 the hint wraps ("Ask Rho to / do something") instead of cutting short (all `-ax` shots).
- `sheet-09-connection.png`: connection lost and resumed.
  - `09-session-reconnecting`, `09-session-failed`, `09-resume-connecting`: the machine's line on top; Stop is disabled while it isn't connected.
  - `09-resume-caught-up`: the turn ended while the app was away, so it says "Worked" without a time.
  - `09-session-cant-follow` (new): attaching again after a reconnect failed, in rho's words.
