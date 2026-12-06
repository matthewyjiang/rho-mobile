#if DEBUG
import RhoMobileCore
import SwiftUI

/// One screen state the mockups show, by the name its shots carry. The app
/// opens one with `-mockup <name>` (scripts/shoot-mockups.sh), and each has
/// a preview below.
struct Mockup: Identifiable {
    let id: String
    var layout = Layout()
    var path: [Route] = []
    var tab: AppRoot.Tab = .sessions
    var seed = Seed()
    /// A screen iOS draws, composed, in place of the app.
    var system: SystemScreen?
    /// What the fixtures' store changes for this state.
    var change: @MainActor (Store) -> Void = { _ in }

    @MainActor func store() -> Store {
        let store = Fixtures.store(now: Self.now)
        change(store)
        return store
    }

    /// One fixed clock, so every shot says the same ages.
    static let now = Date(timeIntervalSince1970: 1_796_550_000)

    static let all: [Mockup] = pair + machines + list + session + approval + questions + devices + notification + connection

    static func named(_ name: String) -> Mockup? { all.first { $0.id == name } }

    // MARK: 1. Pair

    static let pairingCode = Fixtures.pairing(now: now).pairing
    static let nothingPaired: @MainActor (Store) -> Void = { $0.machines = []; $0.rows = [] }

    static let pair = [
        Mockup(id: "01-pair-empty", seed: Seed(sheet: .pairMachine(PairView.Start())), change: nothingPaired),
        Mockup(id: "01-pair-pasted", seed: Seed(sheet: .pairMachine(PairView.Start(code: pairingCode))), change: nothingPaired),
        Mockup(id: "01-pair-used", seed: Seed(sheet: .pairMachine(PairView.Start(code: pairingCode, refusal: .used))), change: nothingPaired),
        Mockup(id: "01-pair-expired", seed: Seed(sheet: .pairMachine(PairView.Start(code: pairingCode, refusal: .expired))), change: nothingPaired),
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
        MachineSummary(id: "pi", label: "pi", address: "ws://100.80.1.9:8767/ws", state: .failed(failure: .failed("Connection refused (os error 61)")), canPush: true),
    ]

    static let machines = [
        Mockup(id: "02-machines", path: [.machines]),
        Mockup(id: "02-machines-states", path: [.machines]) { $0.machines = failures },
        Mockup(id: "02-machine", path: [.machines, .machine(Fixtures.workstation)]),
        Mockup(id: "02-machine-refused", path: [.machines, .machine("nas")]) { $0.machines = failures },
    ]

    // MARK: 3. Session list

    static let tabs = Layout(needsYou: .tab, machines: .filter)
    static let above = Layout(needsYou: .section, machines: .above)

    static let list = [
        Mockup(id: "03-list-section"),
        Mockup(id: "03-list-section-filtered", seed: Seed(machineFilter: Fixtures.workstation)),
        Mockup(id: "03-list-tab", layout: tabs),
        Mockup(id: "03-list-tab-needs-you", layout: tabs, tab: .needsYou),
        Mockup(id: "03-list-above", layout: above),
        Mockup(id: "03-list-above-machine", layout: above, path: [.machineSessions(Fixtures.workstation)]),
        Mockup(id: "03-list-empty") { $0.rows = [] },
        Mockup(id: "03-list-no-machines", change: nothingPaired),
        Mockup(id: "03-list-offline") { store in
            store.machines[0].state = .reconnecting
            store.machines[1].state = .failed(failure: .failed("Network is unreachable (os error 51)"))
        },
    ]

    // MARK: 4. Session

    static let tally = Route.session(Fixtures.tally)

    static let session = [
        Mockup(id: "04-session-streaming", path: [tally]),
        Mockup(id: "04-session-steer", path: [tally], seed: Seed(draft: "Also cover three-way ties", focusComposer: true)),
        Mockup(id: "04-session-done", path: [tally]) { $0.transcripts[Fixtures.tally] = Fixtures.tallyDone },
        Mockup(id: "04-session-keyboard", path: [tally], seed: Seed(draft: "Now add a --json flag", focusComposer: true)) {
            $0.transcripts[Fixtures.tally] = Fixtures.tallyDone
        },
    ]

    // MARK: 5. Approval

    static let flaky = Route.session(Fixtures.flaky)

    static let approval = [
        Mockup(id: "05-approval", path: [flaky]),
        Mockup(id: "05-approval-deny-reason", path: [flaky], seed: Seed(card: CardSeed(input: Fixtures.approval.id, text: "Run it 50 times, not once"))),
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
        Mockup(id: "09-resume-caught-up", path: [tally]) { $0.transcripts[Fixtures.tally] = Fixtures.tallyDone },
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
            AppRoot(layout: mockup.layout, tab: mockup.tab, path: mockup.path, seed: mockup.seed)
                .environment(store)
        }
    }
}

#Preview("Session list") { MockupHost(mockup: .named("03-list-section")!) }
#Preview("Needs you as a tab") { MockupHost(mockup: .named("03-list-tab")!) }
#Preview("Machines above the list") { MockupHost(mockup: .named("03-list-above")!) }
#Preview("Offline") { MockupHost(mockup: .named("03-list-offline")!) }
#Preview("Session streaming") { MockupHost(mockup: .named("04-session-streaming")!) }
#Preview("Approval") { MockupHost(mockup: .named("05-approval")!) }
#Preview("Questions") { MockupHost(mockup: .named("06-questions-multi")!) }
#Preview("Devices") { MockupHost(mockup: .named("07-devices")!) }
#Preview("Pair") { MockupHost(mockup: .named("01-pair-used")!) }
#Preview("Machines") { MockupHost(mockup: .named("02-machines-states")!) }
#Preview("Reconnecting") { MockupHost(mockup: .named("09-session-reconnecting")!) }
#endif
