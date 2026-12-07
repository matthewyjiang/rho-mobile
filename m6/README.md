# M6 shots: approvals, plans, secrets, questions

Shot with `scripts/shoot-mockups.sh` in the iOS 26.5 Simulator on an iPhone 17, each state light and dark, at the default text size and AX2 (`-ax`). Images only, not for merging.

- `sheet-05-approval.png`: the approval card, layout (a).
  - `05-approval`: Allow once, Allow for this session, Deny, full width. The title is the agent's text as written, backticks and all.
  - `05-approval-deny-reason`: Deny opened the reason, focused, with Cancel and a red Deny that sends it. New: the title shows whole at AX2 with the keyboard up (it lost its last line before).
  - `05-approval-failed` (new): the answer didn't land; the card stays, with the reason in rho's words.
  - `05-approval-long`, `05-approval-long-deny-reason` (new): a heredoc to approve. Past a quarter of the screen the title scrolls, whole, and the answers stay on screen, with the keyboard up too.
- `sheet-05-plan.png`: a plan approval.
  - `05-plan` (changed): the plan's first lines and Review plan.
  - `05-plan-sheet` (new): the plan in its own sheet, which scrolls at any text size; the feedback field above the answers, at the bottom.
- `sheet-05-secret.png`: `05-secret`, as #3 built it.
- `sheet-06-questions.png`: the questions card and its form sheet, single and multiple questions. New: a question's help (the agent's) shows under it (`06-questions-multi`).
- `sheet-04-composer.png`: the composer, whose bar is now a safe-area inset rather than a `safeAreaBar` (see the PR): streaming, steer, keyboard, a refused send.
