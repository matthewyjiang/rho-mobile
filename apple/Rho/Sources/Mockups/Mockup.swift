#if DEBUG
import Foundation
import RhoMobileCore
import SwiftUI

/// One screen state the mockups show, by the name its shots carry. The app
/// opens one with `-mockup <name>` (scripts/shoot-mockups.sh), and each has
/// a preview below.
struct Mockup: Identifiable {
    let id: String
    var path: [Route] = []
    var seed = Seed()
    /// A screen iOS draws, composed, in place of the app.
    var system: SystemScreen?
    /// What the fixtures' store changes for this state.
    var change: @MainActor (Store) -> Void = { _ in }

    @MainActor func store() -> Store {
        let store = id == "15-bot-folders-unread" ? Fixtures.store(choices: [:]) : Fixtures.store()
        change(store)
        return store
    }

    static let all: [Mockup] = pair + machines + list + session + approval + questions + devices + notification + connection
        + agents + start + pictures + markdown + tables + settings + surfaces + bots

    static func named(_ name: String) -> Mockup? { all.first { $0.id == name } }

    // MARK: 1. Pair

    static let pairingCode = Fixtures.pairing().pairing
    static let nothingPaired: @MainActor (Store) -> Void = { $0.machines = []; $0.list = .empty }

    static let pair = [
        Mockup(id: "01-pair-empty", seed: Seed(sheet: .pairMachine(PairView.Start())), change: nothingPaired),
        Mockup(id: "01-pair-pasted", seed: Seed(sheet: .pairMachine(PairView.Start(code: pairingCode))), change: nothingPaired),
        Mockup(id: "01-pair-used", seed: Seed(sheet: .pairMachine(PairView.Start(code: pairingCode, problem: .refused(.Used)))), change: nothingPaired),
        Mockup(id: "01-pair-expired", seed: Seed(sheet: .pairMachine(PairView.Start(code: pairingCode, problem: .refused(.Expired)))), change: nothingPaired),
        Mockup(id: "01-pair-pairing", seed: Seed(sheet: .pairMachine(PairView.Start(code: pairingCode, pairing: true))), change: nothingPaired),
        Mockup(id: "01-pair-unreachable", seed: Seed(sheet: .pairMachine(PairView.Start(
            code: pairingCode,
            problem: .refused(.Failed(message: "couldn't reach the bridge at wss://workstation.tail1234.ts.net/ws: Connection refused (os error 61)"))
        ))), change: nothingPaired),
        Mockup(id: "01-pair-not-kept", seed: Seed(sheet: .pairMachine(PairView.Start(
            code: pairingCode,
            problem: .notKept("A required entitlement isn't present.")
        ))), change: nothingPaired),
    ]

    // MARK: 2. Machines

    static let failures: [MachineSummary] = [
        MachineSummary(id: "workstation", label: "workstation", address: "wss://workstation.tail1234.ts.net/ws", state: .connected, canPush: true),
        MachineSummary(id: "devbox", label: "devbox", address: "ws://100.75.54.239:8767/ws", state: .reconnecting, canPush: true),
        MachineSummary(id: "laptop", label: "laptop", address: "wss://laptop.tail1234.ts.net/ws", state: .connecting, canPush: true),
        MachineSummary(id: "nas", label: "nas", address: "wss://nas.tail1234.ts.net/ws", state: .failed(failure: .refused(.token)), canPush: true),
        MachineSummary(id: "build", label: "build", address: "wss://build.tail1234.ts.net/ws", state: .failed(failure: .newerDaemon), canPush: true),
        MachineSummary(id: "old", label: "old-mini", address: "wss://old-mini.tail1234.ts.net/ws", state: .failed(failure: .olderDaemon(cost: nil)), canPush: true),
        MachineSummary(id: "home", label: "home", address: "ws://192.168.1.20:8767/ws", state: .failed(failure: .refused(.untrusted(host: "192.168.1.20", network: nil))), canPush: true),
        MachineSummary(
            id: "vault", label: "vault", address: "wss://vault.lan/ws",
            state: .failed(failure: .refused(.certificate(host: "vault.lan", problem: .other("“vault.lan” certificate is not trusted: -67843")))),
            canPush: true
        ),
        MachineSummary(id: "pi", label: "pi", address: "ws://100.80.1.9:8767/ws", state: .failed(failure: .failed("Connection refused (os error 61)")), canPush: true),
        MachineSummary(id: "mini", label: "mac-mini", address: "wss://mac-mini.tail1234.ts.net/ws", state: .failed(failure: .refused(.noToken)), canPush: true),
    ]

    static let machines = [
        Mockup(id: "02-machines", path: [.machines]),
        Mockup(id: "02-machines-states", path: [.machines]) { $0.machines = failures },
        Mockup(id: "02-machine", path: [.machines, .machine(Fixtures.workstation)]),
        Mockup(id: "02-machine-push-off", path: [.machines, .machine(Fixtures.devbox)]),
        Mockup(id: "02-machine-push-on", path: [.machines, .machine(Fixtures.devbox)]) {
            $0.setPush(true, machine: Fixtures.devbox)
        },
        Mockup(id: "02-machine-push-denied", path: [.machines, .machine(Fixtures.devbox)]) {
            $0.pushCenter.notificationsDenied = true
        },
        Mockup(id: "02-machine-push-denied-on", path: [.machines, .machine(Fixtures.devbox)]) {
            $0.setPush(true, machine: Fixtures.devbox)
            $0.pushCenter.notificationsDenied = true
        },
        Mockup(id: "02-machine-push-unavailable", path: [.machines, .machine(Fixtures.devbox)]) {
            $0.machines[1].canPush = false
        },
        Mockup(id: "02-machine-refused", path: [.machines, .machine("nas")]) { $0.machines = failures },
        Mockup(id: "02-machine-join-offer", path: [.machines, .machine(Fixtures.workstation)]),
        Mockup(id: "02-machine-join-mixed", path: [.machines, .machine(Fixtures.workstation)]) {
            $0.joins[Fixtures.workstation] = Fixtures.joinMixed
        },
        Mockup(id: "02-machine-join-failures", path: [.machines, .machine(Fixtures.workstation)]) {
            $0.joins[Fixtures.workstation] = Fixtures.joinFailures
        },
    ]

    // MARK: 3. Session list

    static let offline: @MainActor (Store) -> Void = { store in
        store.machines[0].state = .reconnecting
        store.machines[1].state = .failed(failure: .failed("Network is unreachable (os error 51)"))
    }

    static let list = [
        Mockup(id: "03-list"),
        // The leads' cards folded under their header, which says what waits.
        Mockup(id: "03-list-leads-folded") { $0.list = Fixtures.list(.init(leadsFolded: true)) },
        Mockup(id: "03-list-leads-tallies") {
            $0.list = Fixtures.list(.init(leadsFolded: true, releaseDone: true))
        },
        // The Snoozed and Settled shelves opened, the settled one paged, on
        // a quiet day.
        Mockup(id: "03-list-shelves") { $0.list = Fixtures.list(.init(shelvesOpen: true, quiet: true)) },
        // Kept to one machine, in the core: its leads and sessions alone.
        Mockup(id: "03-list-filtered", seed: Seed(machineFilter: Fixtures.workstation)) {
            $0.list = Fixtures.list(.init(only: Fixtures.workstation))
        },
        Mockup(id: "03-list-loading") { store in
            store.list = .empty
            store.listStates = [:]
        },
        Mockup(id: "03-list-empty") { $0.list = .empty },
        Mockup(id: "03-list-no-machines", change: nothingPaired),
        Mockup(id: "03-list-offline", change: offline),
        // A move the daemon refused, over the list the row went back to.
        Mockup(id: "03-list-move-refused") { $0.moveProblem = "this machine's rho is from before session marks" },
        // The devbox's list didn't read: its rows stand as last read.
        Mockup(id: "03-list-stale") { $0.listStates[Fixtures.devbox] = .stale(message: "the daemon didn't answer in time") },
    ]

    static let settings = [
        Mockup(id: "13-settings", path: [.settings]),
        Mockup(id: "13-settings-offline", path: [.settings], change: offline),
        Mockup(id: "13-settings-unpaired", path: [.settings], change: nothingPaired),
    ]

    // MARK: 4. Session

    static let tally = Route.session(Fixtures.tally)

    static let done: @MainActor (Store) -> Void = { $0.timelines[Fixtures.tally] = Fixtures.tallyDone }
    /// The finished turn's working, open.
    static let worked = Folds(open: [Fixtures.tallyDone.fold(of: Fixtures.tallyDone.turns.last!)])
    /// Its last work row: the edits and the tests.
    static let edits = Fixtures.tallyDone.rows.compactMap { row -> WorkRow? in if case let .work(work) = row { work } else { nil } }.last!
    /// That row's steps listed.
    static let steps = Folds(open: worked.open.union([.row(edits.entry)]))
    /// A draft on its way.
    static let jsonFlag = "Now add a --json flag"
    /// A draft of three lines: the composer grows, Send at its foot.
    static let threeLines = "Now add a --json flag\nwith one object per tally\nand say so in the README"
    /// The screenshot attached to a draft, as pasted or picked.
    static let pendingScreenshot = PendingAttachment(
        name: "Screenshot.png",
        payload: .image(bytes: Fixtures.screenshot, mimeType: "image/png"),
        preview: Fixtures.screenshot
    )
    /// A text file attached to a draft, as Files picks one.
    static let pendingNotes = PendingAttachment(
        name: "notes.md",
        payload: .resource(uri: "file:///tmp/notes.md", text: "# Notes\n"),
        preview: nil
    )
    static let attachmentsDraft = Seed(
        draft: "What do you see?",
        attachments: [pendingScreenshot, pendingNotes]
    )

    static func splitWork(_ first: Int) -> Mockup {
        Mockup(id: "04-session-history-work-\(first)", path: [tally], seed: Seed(transcriptY: 0)) { store in
            store.timelines[Fixtures.tally] = Fixtures.workHistory(from: first)
            store.mockHistory = { _ in Fixtures.workHistory(from: 0) }
        }
    }

    static let session = [
        splitWork(3), splitWork(4),
        Mockup(id: "04-session-streaming", path: [tally]),
        Mockup(id: "04-session-steer", path: [tally], seed: Seed(draft: "Also cover three-way ties", focusComposer: true)),
        Mockup(id: "04-session-done", path: [tally], change: done),
        Mockup(id: "04-session-history", path: [tally]) { store in
            store.timelines[Fixtures.tally] = Fixtures.history(from: 11)
            var refuse = true
            store.mockHistory = { page in
                if refuse {
                    refuse = false
                    throw URLError(.networkConnectionLost)
                }
                return Fixtures.history(from: Int(page))
            }
        },
        Mockup(id: "04-session-command-notice", path: [tally]) { store in
            let command = """
            Completed · set -e;
            python3 - <<'PY'
            from collections import Counter
            words = 'pear apple apple plum pear'.split()
            counts = Counter(words)
            for word in sorted(counts):
                print(word, counts[word])
            print('Tally complete')
            PY
            """
            store.timelines[Fixtures.tally] = Fixtures.timeline([
                Fixtures.user("Count the fruit in the sample."),
                Fixtures.card("Started", .notable, .accent, detail: "Reading the sample."),
                Fixtures.card(command, .notable, .success, detail: "Three distinct fruits.", isProcess: true),
            ], state: .idle)
        },
        Mockup(id: "04-session-worked", path: [tally], seed: Seed(folds: worked), change: done),
        Mockup(id: "04-session-steps", path: [tally], seed: Seed(folds: steps), change: done),
        Mockup(id: "04-session-step", path: [tally], seed: Seed(folds: Folds(
            open: steps.open.union([.step(edits.steps[0].entry)])
        )), change: done),
        // Lines too long for the phone, each cut to one, its facts whole.
        Mockup(id: "04-session-long-steps", path: [tally], seed: Seed(folds: Folds(
            open: [.row(Fixtures.longSteps.rows[1].entry)]
        ))) { $0.timelines[Fixtures.tally] = Fixtures.longSteps },
        Mockup(id: "04-session-keyboard", path: [tally], seed: Seed(draft: jsonFlag, focusComposer: true), change: done),
        // Long enough to cross the navigation bar: at its newest rows,
        // scrolled up, and each with the keyboard up.
        Mockup(id: "04-session-paste", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.tallyPaste },
        Mockup(id: "04-session-long", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.tallyLong },
        Mockup(id: "04-session-long-scrolled", path: [tally], seed: Seed(transcriptY: 420)) {
            $0.timelines[Fixtures.tally] = Fixtures.tallyLong
        },
        Mockup(id: "04-session-long-keyboard", path: [tally], seed: Seed(draft: jsonFlag, focusComposer: true)) {
            $0.timelines[Fixtures.tally] = Fixtures.tallyLong
        },
        Mockup(id: "04-session-long-scrolled-keyboard", path: [tally], seed: Seed(
            draft: jsonFlag, focusComposer: true, transcriptY: 420
        )) { $0.timelines[Fixtures.tally] = Fixtures.tallyLong },
        Mockup(id: "04-session-lines", path: [tally], seed: Seed(draft: threeLines, focusComposer: true), change: done),
        // An image and a text file attached to the draft.
        Mockup(id: "04-session-attachments", path: [tally], seed: attachmentsDraft, change: done),
        // A picked attachment that would carry the message over the daemon's line limit.
        Mockup(id: "04-session-attachment-over-limit", path: [tally], seed: Seed(
            draft: "What do you see?",
            attachments: [pendingScreenshot],
            attachmentProblem: "The message is 16.1 MiB encoded, over the 16.0 MiB the daemon reads in one message; send fewer or smaller attachments"
        ), change: done),
        // The keyboard up for nothing typed yet: Send greyed.
        Mockup(id: "04-session-composing", path: [tally], seed: Seed(focusComposer: true), change: done),
        // Opened, before the attach's replay is in.
        Mockup(id: "04-session-attaching", path: [tally]) { $0.timelines[Fixtures.tally] = nil },
        Mockup(id: "04-session-sending", path: [tally], seed: Seed(draft: jsonFlag, sending: true), change: done),
        Mockup(id: "04-session-send-failed", path: [tally], seed: Seed(
            draft: jsonFlag, problem: "session already has a turn in progress"
        ), change: done),
        // The running turn waits to ask the provider again.
        Mockup(id: "04-session-retrying", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.tallyRetrying },
        Mockup(id: "04-session-handoff-running", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.afterATurn(Fixtures.handoff(from: Fixtures.opus, to: Fixtures.gpt, .running)) },
        Mockup(id: "04-session-handoff-done", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.afterATurn(Fixtures.handoff(from: Fixtures.opus, to: Fixtures.gpt, Fixtures.handedOff())) },
        Mockup(id: "04-session-handoff-failed", path: [tally]) {
            $0.timelines[Fixtures.tally] = Fixtures.afterATurn(Fixtures.handoff(
                from: Fixtures.opus, to: Fixtures.gpt, .failed(reason: "rate limited", kept: Fixtures.opus)
            ))
        },
        // One provider on both sides, then /handoff, which keeps the model.
        Mockup(id: "04-session-handoff-same-provider", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.afterATurn(Fixtures.handoff(from: Fixtures.sonnet, to: Fixtures.opus, Fixtures.handedOff())) },
        Mockup(id: "04-session-handoff-restart", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.afterATurn(Fixtures.handoff(from: nil, to: Fixtures.opus, Fixtures.handedOff())) },
        Mockup(id: "04-session-handoff-unknown-provider", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.afterATurn(Fixtures.handoff(from: Fixtures.opus, to: Fixtures.custom, Fixtures.handedOff())) },
        Mockup(id: "04-session-handoff-long-name", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.afterATurn(Fixtures.handoff(from: Fixtures.opus, to: Fixtures.longName, Fixtures.handedOff())) },
        Mockup(id: "04-session-handoff-long-failure", path: [tally]) {
            $0.timelines[Fixtures.tally] = Fixtures.afterATurn(Fixtures.handoff(
                from: Fixtures.opus, to: Fixtures.longName,
                .failed(reason: "the provider answered 529 overloaded three times in a row", kept: Fixtures.opus)
            ))
        },
        // To another runtime, which can't run the session's mode.
        Mockup(id: "04-session-handoff-runtime", path: [tally]) {
            $0.timelines[Fixtures.tally] = Fixtures.afterATurn(Fixtures.handoff(
                from: HandoffModel(name: "Rho · GPT-5.5", logo: "openai"),
                to: HandoffModel(name: "Antigravity · Gemini 4 Neon", logo: "antigravity"),
                Fixtures.handedOff(HandoffMode(from: "Auto", to: "Supervised", runtime: "Antigravity"))
            ))
        },
        // A compaction and a handoff stay showing in a folded turn.
        Mockup(id: "04-session-handoff-folded", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.handedOffMidTurn },
        Mockup(id: "04-session-deleted", path: [tally]) { store in
            done(store)
            store.detached[Fixtures.tally] = .deleted
        },
        // A lead's transcript with its orchestrator's report: one row,
        // then opened, its body under it.
        Mockup(id: "04-session-report", path: [.session(Fixtures.shipLead)]),
        Mockup(id: "04-session-report-open", path: [.session(Fixtures.shipLead)], seed: Seed(folds: reportOpen)),
        // A subagent's session while its run writes it: no composer, only
        // its status line; then with a follow-up kept while its parent
        // writes. After the run, rho's own subagent takes a follow-up;
        // another runtime's does not.
        Mockup(id: "04-subagent-running", path: [.session(Fixtures.subagent)], change: subagenting(Fixtures.subagentRunning)),
        Mockup(id: "04-subagent-running-kept", path: [.session(Fixtures.subagent)], seed: Seed(draft: "Look further"), change: subagenting(Fixtures.subagentKept)),
        Mockup(id: "04-subagent-ended-rho", path: [.session(Fixtures.subagent)], change: subagenting(Fixtures.subagentEnded)),
        Mockup(id: "04-subagent-ended-non-rho", path: [.session(Fixtures.subagent)], change: subagenting(Fixtures.subagentEndedNonRho)),
        // Messages another session, rho, or an unnamed sender wrote, beside
        // the person's own bubble; the titled session's opened to its body.
        Mockup(id: "04-session-long-message", path: [tally], seed: Seed(transcriptY: 0)) {
            $0.timelines[Fixtures.tally] = Fixtures.longMessage
        },
        Mockup(id: "04-session-long-message-open", path: [tally], seed: Seed(
            folds: Folds(open: [.message(0)]), transcriptY: 0
        )) {
            $0.timelines[Fixtures.tally] = Fixtures.longMessage
        },
        Mockup(id: "04-session-message-origins", path: [tally]) {
            $0.timelines[Fixtures.tally] = Fixtures.messageOrigins
        },
        Mockup(id: "04-session-message-origin-open", path: [tally], seed: Seed(folds: Fixtures.messageOriginOpen, transcriptY: 0)) {
            $0.timelines[Fixtures.tally] = Fixtures.messageOrigins
        },
    ]

    /// Shows subagent fixture `timeline`: its row only in the list's row
    /// table, as the session list hides the subagents themselves.
    static func subagenting(_ timeline: LoadedTimeline) -> @MainActor (Store) -> Void {
        { store in
            store.list.rows.append(Fixtures.subagentRow)
            store.timelines[Fixtures.subagent] = timeline
        }
    }

    /// The Ship lead's report, open.
    static let reportOpen = Folds(open: Set(Fixtures.shipReported.rows.compactMap { row in
        if case let .notice(entry, _, _) = row { .notice(entry) } else { nil }
    }))

    // MARK: 5. Approval

    static let flaky = Route.session(Fixtures.flaky)

    /// A reason typed to deny with.
    static let denyReason = CardState(text: "Run it 50 times, not once", reasonOpen: true)

    /// The flaky session asking for a secret instead.
    static let secreting: @MainActor (Store) -> Void = { $0.timelines[Fixtures.flaky]?.inputs = [Fixtures.secret] }

    /// The flaky session asking to run a long command instead.
    static let longAsking: @MainActor (Store) -> Void = { $0.timelines[Fixtures.flaky]?.inputs = [Fixtures.longApproval] }

    /// The flaky session asking to carry out its plan instead.
    static let planning: @MainActor (Store) -> Void = { $0.timelines[Fixtures.flaky]?.inputs = [Fixtures.planApproval] }

    static let approval = [
        Mockup(id: "05-approval", path: [flaky]),
        Mockup(id: "05-approval-composing", path: [flaky], seed: Seed(draft: "Try the reconnect test", focusComposer: true)),
        Mockup(id: "05-approval-literal", path: [flaky]) { store in
            var input = Fixtures.approval
            input.title = "Run `echo '[docs](https://example.org)'`?"
            input.description = "**Review** [target](https://example.org)"
            store.timelines[Fixtures.flaky]?.inputs = [input]
        },
        Mockup(id: "05-approval-deny-reason", path: [flaky], seed: Seed(cards: [Fixtures.approval: denyReason])),
        Mockup(id: "05-approval-failed", path: [flaky], seed: Seed(cards: [
            Fixtures.approval: CardState(problem: "devbox isn't connected"),
        ])),
        Mockup(id: "05-approval-long", path: [flaky], change: longAsking),
        Mockup(id: "05-approval-long-deny-reason", path: [flaky], seed: Seed(cards: [
            Fixtures.longApproval: CardState(text: "Read the log instead", reasonOpen: true),
        ]), change: longAsking),
        Mockup(id: "05-plan", path: [flaky], change: planning),
        Mockup(id: "05-plan-sheet", path: [flaky], seed: Seed(cards: [
            Fixtures.planApproval: CardState(text: "Keep the retry loop for the CI image", sheetOpen: true),
        ]), change: planning),
        Mockup(id: "05-secret", path: [flaky], change: secreting),
    ]

    // MARK: 6. Questions

    static let blog = Route.session(Fixtures.blog)
    static let tool = Route.session(Fixtures.tool)

    static let questions = [
        Mockup(id: "06-questions-card", path: [tool]),
        Mockup(id: "06-questions-single", path: [blog], seed: Seed(cards: [Fixtures.blogQuestions: CardState(sheetOpen: true)])),
        Mockup(id: "06-questions-multi", path: [tool], seed: Seed(cards: [Fixtures.toolQuestionsInput: CardState(sheetOpen: true)])),
        // Sent, until the daemon takes it: the form greys.
        Mockup(id: "06-questions-sending", path: [tool], seed: Seed(cards: [
            Fixtures.toolQuestionsInput: CardState(sheetOpen: true, sending: true),
        ])),
    ]

    // MARK: 7. Devices

    static let devicesRoute: [Route] = [.machines, .machine(Fixtures.workstation), .devices(machine: Fixtures.workstation)]

    static let devices = [
        Mockup(id: "07-devices", path: devicesRoute),
        Mockup(id: "07-devices-revoke", path: devicesRoute, seed: Seed(revoking: "old-ipad")),
        // Revoking the phone itself removes the machine here.
        Mockup(id: "07-devices-revoke-this", path: devicesRoute, seed: Seed(revoking: "iPhone")),
        Mockup(id: "07-devices-failed", path: devicesRoute) {
            $0.devices[Fixtures.workstation] = DeviceList(problem: "this machine's rho is too old to manage paired devices")
        },
        // A rho before 3.14 revokes in its own store, which may not be the bridge's.
        Mockup(id: "07-devices-old-rho", path: devicesRoute) { $0.devices[Fixtures.workstation]?.revokesOnTheBridge = false },
        Mockup(id: "07-pair-device", path: devicesRoute, seed: Seed(sheet: .pairDevice(PairDeviceSheet.Start(mint: .shown(Fixtures.pairing()))))),
        Mockup(id: "07-pair-device-expired", path: devicesRoute, seed: Seed(sheet: .pairDevice(PairDeviceSheet.Start(
            mint: .shown(PairingCode(pairing: Fixtures.pairing().pairing, expiresAt: Fixtures.t - 5))
        )))),
        Mockup(id: "07-pair-device-failed", path: devicesRoute, seed: Seed(sheet: .pairDevice(PairDeviceSheet.Start(
            mint: .failed("no bridge is set up on this machine: run `rho daemon bridge setup`")
        )))),
    ]

    // MARK: 8. Notifications (the system draws these; see the script)

    static let notification = [
        Mockup(id: "08-lock-screen", system: .lockScreen),
        Mockup(id: "08-lock-screen-actions", system: .lockScreenActions),
        Mockup(id: "08-lock-screen-sealed", system: .lockScreenSealed),
        Mockup(id: "08-banner", system: .banner),
        Mockup(id: "08-permission", path: [.machines, .machine(Fixtures.devbox)]) { store in
            // As a tap on the toggle does: iOS asks over the screen.
            store.setPush(true, machine: Fixtures.devbox)
            Task { _ = try? await store.pushCenter.askForNotifications() }
        },
        Mockup(id: "08-opened", path: [flaky]),
    ]

    // MARK: 9. Connection

    static let connection = [
        Mockup(id: "09-session-reconnecting", path: [tally]) { $0.machines[0].state = .reconnecting },
        Mockup(id: "09-session-failed", path: [tally]) {
            $0.machines[0].state = .failed(failure: .failed("Network is unreachable (os error 51)"))
        },
        Mockup(id: "09-resume-connecting", path: [tally]) { $0.machines[0].state = .connecting },
        // Caught up after a resume: the turn that ended while the app was
        // away has the daemon's time.
        Mockup(id: "09-resume-caught-up", path: [tally], change: done),
        // Attaching it again after the reconnect failed.
        Mockup(id: "09-session-cant-follow", path: [tally]) { store in
            done(store)
            store.detached[Fixtures.tally] = .failed(message: "session s-tally not found")
        },
    ]

    // MARK: 10. Agents

    private static let ship = Route.session(Fixtures.shipLead)
    private static let wire = Route.session(Fixtures.wireOrchestrator)

    static let agents = [
        // The lead's whole tree: the requests under it, each workstream
        // over its workers, its own subagent, the finished part folded.
        Mockup(id: "10-agents-lead", path: [ship, .agents(Fixtures.shipLead)]),
        Mockup(id: "10-agents-lead-finished", path: [ship, .agents(Fixtures.shipLead)], seed: Seed(finishedOpen: true)),
        // An orchestrator's workers, opened from the lead's card, by what
        // they need.
        Mockup(id: "10-agents-orchestrator", path: [wire, .agents(Fixtures.wireOrchestrator)], seed: Seed(finishedOpen: true)),
        // The session screen offers them, counted.
        Mockup(id: "10-agents-button", path: [wire]),
    ]
}

extension Mockup {
    // MARK: 11. Start a session or a lead

    static func starting(_ start: StartView.Setup) -> Seed {
        Seed(sheet: .start(start))
    }

    static let newSession = StartView.Setup(kind: .session, machine: Fixtures.workstation)
    static let newLead = StartView.Setup(kind: .lead, machine: Fixtures.workstation, picked: [Fixtures.rhoUI, Fixtures.rho])
    static let fixFlake = "Fix the flaky reconnect test in link.rs"

    static let start = [
        // Opened from the list's "+": the most recent project, its checkout.
        Mockup(id: "11-new-session", seed: starting(newSession)),
        // Set up: a new worktree, Claude Code on Opus, the prompt typed.
        Mockup(id: "11-new-session-set-up", seed: starting(with(newSession) {
            $0.checkout = .newWorktree
            $0.runtime = .claudeCode
            $0.model = Fixtures.startChoices.runtimes[1].models[1]
            $0.prompt = fixFlake
        })),
        // The prompt being written, the keyboard up: one line, then three.
        Mockup(id: "11-new-session-typing", seed: starting(with(newSession) {
            $0.prompt = fixFlake
            $0.focusPrompt = true
        })),
        Mockup(id: "11-new-session-lines", seed: starting(with(newSession) {
            $0.prompt = threeLines
            $0.focusPrompt = true
        })),
        Mockup(id: "11-new-session-projects", seed: starting(with(newSession) { $0.pages = [.projects] })),
        Mockup(id: "11-new-session-browse", seed: starting(with(newSession) {
            $0.pages = [.projects, .folder("\(Fixtures.home)/Projects")]
        })),
        Mockup(id: "11-new-session-starting", seed: starting(with(newSession) {
            $0.prompt = fixFlake
            $0.starting = true
        })),
        Mockup(id: "11-new-session-failed", seed: starting(with(newSession) {
            $0.checkout = .newWorktree
            $0.prompt = fixFlake
            $0.problem = "could not create worktree: a branch named rho/rho-ui-2f1c already exists"
        })),
        Mockup(id: "11-new-lead", seed: starting(with(newLead) { $0.prompt = "Ship pairing by QR code across rho and rho-ui" })),
        Mockup(id: "11-new-lead-projects", seed: starting(with(newLead) { $0.pages = [.projects] })),
    ]

    private static func with(_ start: StartView.Setup, _ change: (inout StartView.Setup) -> Void) -> StartView.Setup {
        var start = start
        change(&start)
        return start
    }
}


extension Mockup {
    // MARK: 10. Pictures

    static let pictured = Route.session(Fixtures.pictured)

    /// The sessions the picture and Markdown mockups open, finished.
    static let media: @MainActor (Store) -> Void = { store in
        store.list.rows += Fixtures.mediaRows
        store.timelines[Fixtures.pictured] = Fixtures.picturedDone
        store.timelines[Fixtures.notes] = Fixtures.notesDone
        store.timelines[Fixtures.diagram] = Fixtures.diagramDone
    }

    /// The reply's chart, as the transcript names it.
    static let chart = PictureKey(session: Fixtures.pictured, image: .file(entry: 2, src: "plot.png"))

    static let pictures = [
        // The prompt's screenshot, and the reply's chart and the file it
        // names that isn't there.
        Mockup(id: "10-pictures", path: [pictured], change: media),
        // The turn's working open, with the image `read_file` returned.
        Mockup(id: "10-pictures-tool", path: [pictured], seed: Seed(folds: Folds(open: [.turn(0), .step(1)])), change: media),
        Mockup(id: "10-pictures-full", path: [pictured]) { store in
            media(store)
            store.pictures.viewing = Viewing(key: chart, name: "Latency by build")
        },
    ]

    // MARK: 11. Markdown

    static let markdown = [
        // A heading, a list, a table, code, math and a quote.
        Mockup(id: "11-markdown", path: [.session(Fixtures.notes)], change: media),
        // An image, and a diagram, which shows as its code.
        Mockup(id: "11-markdown-diagram", path: [.session(Fixtures.diagram)], change: media),
        Mockup(id: "11-markdown-long", path: [.session(Fixtures.markdownLong)], seed: Seed(transcriptY: 0)) { store in
            media(store)
            store.timelines[Fixtures.markdownLong] = Fixtures.markdownLongDone
        },
        Mockup(id: "11-markdown-spacing", system: .markdownSpacing),
        Mockup(id: "11-markdown-picture", path: [.session(Fixtures.markdownPicture)], seed: Seed(transcriptY: 0)) { store in
            media(store)
            store.timelines[Fixtures.markdownPicture] = Fixtures.markdownPictureDone
        },
    ]

    // MARK: 12. Tables

    /// One table fixture, opened at the top so its header shows.
    private static func tableMockup(id: String, markdown: String) -> Mockup {
        Mockup(id: id, path: [.session(Fixtures.notes)], seed: Seed(transcriptY: 0)) { store in
            store.list.rows += Fixtures.mediaRows
            store.timelines[Fixtures.notes] = Fixtures.tableDone(markdown)
        }
    }

    static let tables = [
        tableMockup(id: "12-table-narrow", markdown: Fixtures.narrowTable),
        tableMockup(id: "12-table-wide", markdown: Fixtures.wideTable),
        tableMockup(id: "12-table-long", markdown: Fixtures.longTable),
        tableMockup(id: "12-table-mixed", markdown: Fixtures.mixedTable),
    ]
}

extension Mockup {
    // MARK: 14. Surfaces

    /// The tally session's timeline, and the surface it shows.
    private static func showing(_ surface: Surface, in timeline: LoadedTimeline) -> @MainActor (Store) -> Void {
        { store in
            store.timelines[Fixtures.tally] = timeline
            store.surfaces[Fixtures.tally] = [surface.id: surface]
        }
    }

    static let surfaces = [
        Mockup(id: "14-surface-form", path: [tally], change: showing(Fixtures.deployForm, in: Fixtures.surfaceAsked)),
        Mockup(id: "14-surface-invalid", path: [tally], change: showing(Fixtures.deployInvalid, in: Fixtures.surfaceAsked)),
        Mockup(id: "14-surface-closed", path: [tally], change: showing(Fixtures.deployClosed, in: Fixtures.surfaceAsked)),
        Mockup(id: "14-surface-inputs", path: [tally], seed: Seed(transcriptY: 0), change: showing(Fixtures.everyInput, in: Fixtures.surfaceShown)),
        Mockup(id: "14-surface-report", path: [tally], change: showing(Fixtures.buildReport, in: Fixtures.surfaceShown)),
    ]

    // MARK: 15. Bots

    static let bots = [
        Mockup(id: "15-bot-empty", path: [.settings, .bot]) { store in
            store.bots = Fixtures.botsEmpty
        },
        Mockup(id: "15-bot-discord", path: [.settings, .bot]) { store in
            store.bots = Fixtures.botsPresent
        },
        Mockup(id: "15-bot-face-picker", path: [.settings, .bot], seed: Seed(sheet: .addBot(BotAddSheet.Start(
            machine: Fixtures.workstation,
            name: "Mochi",
            face: .cat
        )))) { store in
            store.bots = Fixtures.botsEmpty
        },
        Mockup(id: "15-bot-chat", path: [.session(Fixtures.botChatKey)]) { store in
            store.bots = Fixtures.botsPresent
            store.list = Fixtures.listWithBot()
            store.timelines[Fixtures.botChatKey] = Fixtures.botChatTimeline
        },
        Mockup(id: "15-bot-channel", path: [.session(Fixtures.botChannelEngKey)]) { store in
            store.bots = Fixtures.botsPresent
            store.list = Fixtures.listWithBot()
            store.timelines[Fixtures.botChannelEngKey] = Fixtures.botChannelTimeline
        },
        Mockup(id: "15-bot-unsent", path: [.session(Fixtures.botChatKey)]) { store in
            store.bots = Fixtures.botsPresent
            store.list = Fixtures.listWithBot()
            store.timelines[Fixtures.botChatKey] = Fixtures.botUnsentTimeline
        },
        Mockup(id: "15-bot-working", path: [.session(Fixtures.botChatKey)]) { store in
            store.bots = Fixtures.botsPresent
            store.list = Fixtures.listWithBot()
            store.timelines[Fixtures.botChatKey] = Fixtures.botWorkingTimeline
        },
        Mockup(id: "15-bot-typing", path: [.session(Fixtures.botChatKey)]) { store in
            store.bots = Fixtures.botsPresent
            store.list = Fixtures.listWithBot()
            store.timelines[Fixtures.botChatKey] = Fixtures.botTypingTimeline
        },
        Mockup(id: "15-bot-list") { store in
            store.bots = Fixtures.botsPresent
            store.list = Fixtures.listWithBot()
        },
        // Opening the stand-in failed: the session screen says why, as a
        // session whose attach failed does.
        Mockup(id: "15-bot-open-failed", path: [.session(Fixtures.botStandInKey)]) { store in
            store.bots = Fixtures.botsPresent
            store.list = Fixtures.listWithBotStandIn()
            store.detached[Fixtures.botStandInKey] = .failed(message: "workstation isn't connected")
        },
        // Add folder couldn't read the machine's projects.
        Mockup(id: "15-bot-folders-unread", path: [.settings, .bot]) { store in
            store.bots = Fixtures.botsPresent
        },
    ]
}

/// The screens iOS draws, which the notification mockups compose.
enum SystemScreen {
    case lockScreen, lockScreenActions, lockScreenSealed, banner, markdownSpacing
}

/// A mockup, as the app opens it.
struct MockupHost: View {
    let mockup: Mockup
    @State private var store: Store
    @State private var appearance = AppAppearance.system

    init(mockup: Mockup) {
        self.mockup = mockup
        _store = State(initialValue: mockup.store())
    }

    var body: some View {
        switch mockup.system {
        case .lockScreen: LockScreenMockup()
        case .lockScreenActions: LockScreenMockup(expanded: true)
        case .lockScreenSealed: LockScreenMockup(content: NotificationContent(opened: false))
        case .banner: BannerMockup()
        case .markdownSpacing: MarkdownSpacingMockup()
        case nil:
            if mockup.id == "15-bot-folders-unread" {
                BotAddFolderSheet(
                    machine: Fixtures.workstation,
                    channelId: "ch-eng",
                    sharesFolders: true,
                    existing: []
                )
                .environment(store)
            } else {
                AppRoot(appearance: $appearance, path: mockup.path, seed: mockup.seed)
                    .environment(store)
            }
        }
    }
}

#Preview("Settings") { MockupHost(mockup: .named("13-settings")!) }
#Preview("Session list") { MockupHost(mockup: .named("03-list")!) }
#Preview("Offline") { MockupHost(mockup: .named("03-list-offline")!) }
#Preview("Session streaming") { MockupHost(mockup: .named("04-session-streaming")!) }
#Preview("Session done") { MockupHost(mockup: .named("04-session-done")!) }
#Preview("Approval") { MockupHost(mockup: .named("05-approval")!) }
#Preview("Questions") { MockupHost(mockup: .named("06-questions-multi")!) }
#Preview("Devices") { MockupHost(mockup: .named("07-devices")!) }
#Preview("Pair") { MockupHost(mockup: .named("01-pair-used")!) }
#Preview("Machines") { MockupHost(mockup: .named("02-machines-states")!) }
#Preview("Reconnecting") { MockupHost(mockup: .named("09-session-reconnecting")!) }
#Preview("Agents") { MockupHost(mockup: .named("10-agents-lead")!) }
#Preview("New session") { MockupHost(mockup: .named("11-new-session-set-up")!) }
#Preview("New lead") { MockupHost(mockup: .named("11-new-lead")!) }
#Preview("Pictures") { MockupHost(mockup: .named("10-pictures")!) }
#Preview("Surface") { MockupHost(mockup: .named("14-surface-form")!) }
#Preview("Markdown") { MockupHost(mockup: .named("11-markdown")!) }
#endif
