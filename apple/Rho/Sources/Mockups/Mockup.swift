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
        let store = Fixtures.store()
        change(store)
        return store
    }

    static let all: [Mockup] = pair + machines + list + session + approval + questions + devices + notification + connection
        + pictures + markdown

    static func named(_ name: String) -> Mockup? { all.first { $0.id == name } }

    // MARK: 1. Pair

    static let pairingCode = Fixtures.pairing().pairing
    static let nothingPaired: @MainActor (Store) -> Void = { $0.machines = []; $0.rows = [] }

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
        Mockup(id: "02-machine-refused", path: [.machines, .machine("nas")]) { $0.machines = failures },
    ]

    // MARK: 3. Session list

    static let list = [
        Mockup(id: "03-list"),
        Mockup(id: "03-list-filtered", seed: Seed(machineFilter: Fixtures.workstation)),
        Mockup(id: "03-list-empty") { $0.rows = [] },
        Mockup(id: "03-list-no-machines", change: nothingPaired),
        Mockup(id: "03-list-offline") { store in
            store.machines[0].state = .reconnecting
            store.machines[1].state = .failed(failure: .failed("Network is unreachable (os error 51)"))
        },
        // The devbox's list didn't read: its rows stand as last read.
        Mockup(id: "03-list-stale") { $0.staleLists[Fixtures.devbox] = "the daemon didn't answer in time" },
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

    static let session = [
        Mockup(id: "04-session-streaming", path: [tally]),
        Mockup(id: "04-session-steer", path: [tally], seed: Seed(draft: "Also cover three-way ties", focusComposer: true)),
        Mockup(id: "04-session-done", path: [tally], change: done),
        Mockup(id: "04-session-worked", path: [tally], seed: Seed(folds: worked), change: done),
        Mockup(id: "04-session-steps", path: [tally], seed: Seed(folds: steps), change: done),
        Mockup(id: "04-session-step", path: [tally], seed: Seed(folds: Folds(
            open: steps.open.union([.step(edits.steps[0].entry)])
        )), change: done),
        Mockup(id: "04-session-keyboard", path: [tally], seed: Seed(draft: jsonFlag, focusComposer: true), change: done),
        // Opened, before the attach's replay is in.
        Mockup(id: "04-session-attaching", path: [tally]) { $0.timelines[Fixtures.tally] = nil },
        Mockup(id: "04-session-sending", path: [tally], seed: Seed(draft: jsonFlag, sending: true), change: done),
        Mockup(id: "04-session-send-failed", path: [tally], seed: Seed(
            draft: jsonFlag, problem: "session already has a turn in progress"
        ), change: done),
        // The running turn waits to ask the provider again.
        Mockup(id: "04-session-retrying", path: [tally]) { $0.timelines[Fixtures.tally] = Fixtures.tallyRetrying },
        Mockup(id: "04-session-deleted", path: [tally]) { store in
            done(store)
            store.detached[Fixtures.tally] = .deleted
        },
    ]

    // MARK: 5. Approval

    static let flaky = Route.session(Fixtures.flaky)

    /// A reason typed to deny with.
    static let denyReason = CardSeed(
        input: Fixtures.approval.id,
        text: "Run it 50 times, not once",
        reasonOpen: true
    )

    /// The flaky session asking for a secret instead.
    static let secreting: @MainActor (Store) -> Void = { $0.timelines[Fixtures.flaky]?.inputs = [Fixtures.secret] }

    /// The flaky session asking to carry out its plan instead.
    static let planning: @MainActor (Store) -> Void = { $0.timelines[Fixtures.flaky]?.inputs = [Fixtures.planApproval] }

    static let approval = [
        Mockup(id: "05-approval", path: [flaky]),
        Mockup(id: "05-approval-deny-reason", path: [flaky], seed: Seed(card: denyReason)),
        Mockup(id: "05-plan", path: [flaky], change: planning),
        Mockup(id: "05-secret", path: [flaky], change: secreting),
    ]

    // MARK: 6. Questions

    static let blog = Route.session(Fixtures.blog)
    static let tool = Route.session(Fixtures.tool)

    static let questions = [
        Mockup(id: "06-questions-card", path: [tool]),
        Mockup(id: "06-questions-single", path: [blog], seed: Seed(card: CardSeed(input: Fixtures.blogQuestions.id, questionsOpen: true))),
        Mockup(id: "06-questions-multi", path: [tool], seed: Seed(card: CardSeed(input: Fixtures.toolQuestionsInput.id, questionsOpen: true))),
    ]

    // MARK: 7. Devices

    static let devicesRoute: [Route] = [.machines, .machine(Fixtures.workstation), .devices(machine: Fixtures.workstation)]

    static let devices = [
        Mockup(id: "07-devices", path: devicesRoute),
        Mockup(id: "07-devices-revoke", path: devicesRoute, seed: Seed(revoking: "old-ipad")),
        Mockup(id: "07-pair-device", path: devicesRoute, seed: Seed(sheet: .pairDevice)),
    ]

    // MARK: 8. Notifications (the system draws these; see the script)

    static let notification = [
        Mockup(id: "08-lock-screen", system: .lockScreen),
        Mockup(id: "08-lock-screen-actions", system: .lockScreenActions),
        Mockup(id: "08-lock-screen-sealed", system: .lockScreenSealed),
        Mockup(id: "08-banner", system: .banner),
        Mockup(id: "08-permission", path: [.machines, .machine(Fixtures.devbox)]) {
            // As a tap on the toggle does: iOS asks over the screen.
            $0.setPush(true, machine: Fixtures.devbox)
            Task { await askForNotifications() }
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
}

extension Mockup {
    // MARK: 10. Pictures

    static let pictured = Route.session(Fixtures.pictured)

    /// The sessions the picture and Markdown mockups open, finished.
    static let media: @MainActor (Store) -> Void = { store in
        store.rows += Fixtures.mediaRows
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
    ]
}

/// The screens iOS draws, which the notification mockups compose.
enum SystemScreen {
    case lockScreen, lockScreenActions, lockScreenSealed, banner
}

/// A mockup, as the app opens it.
struct MockupHost: View {
    let mockup: Mockup
    @State private var store: Store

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
        case nil:
            AppRoot(path: mockup.path, seed: mockup.seed)
                .environment(store)
        }
    }
}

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
#Preview("Pictures") { MockupHost(mockup: .named("10-pictures")!) }
#Preview("Markdown") { MockupHost(mockup: .named("11-markdown")!) }
#endif
