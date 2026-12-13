import RhoMobileCore
import SwiftUI

/// The app's top: one navigation stack from the session list.
struct AppRoot: View {
    /// The state the screen the app opens on starts in.
    private let seed: Seed
    /// That screen: the top of the opening stack, or nil for its root.
    private let seeded: Route?
    @State private var path: [Route]
    @Environment(Store.self) private var store
    @FocusedValue(\.sessionComposerFocus) private var composerFocus

    init(path: [Route] = [], seed: Seed = Seed()) {
        self.seed = seed
        seeded = path.last
        _path = State(initialValue: path)
    }

    var body: some View {
        navigation
            .onChange(of: store.pushCenter.pendingOpen, initial: true) { openNotification() }
            #if DEBUG && targetEnvironment(simulator)
            .overlay { testNotifications }
            #endif
            .alert(
                "Couldn't move the session",
                isPresented: Binding(get: { store.moveProblem != nil }, set: { if !$0 { store.moveProblem = nil } }),
                presenting: store.moveProblem
            ) { _ in
                Button("OK") {}
            } message: { problem in
                Text(problem)
            }
            .tint(.rhoAccent)
    }

    private var navigation: some View {
        NavigationStack(path: $path) {
            rootList.navigationDestination(for: Route.self) { route in
                screen(route)
            }
        }
        // The sessions the stack shows are followed, however deep: one
        // stays followed under a screen pushed over it. The top one is on
        // screen.
        .onChange(of: path, initial: true) {
            store.follow(Set(path.compactMap(\.session)), onScreen: path.last?.seen)
        }
        // A notification can put Machines above an open session. Its
        // subscription belongs to the old pairing, not the reused ID.
        .onChange(of: store.machinePairings) { before, after in
            path.removeAll { route in
                guard let id = route.session?.machine, let old = before[id] else { return false }
                return after[id] != old
            }
        }
        // A machine removed, or revoked here, takes its screens with it.
        // Keep unrelated routes in order. SwiftUI may still recreate a view
        // whose position in the stack changes.
        .onChange(of: store.machines.map(\.id)) { _, machines in
            path.removeAll { route in
                route.machine.map { !machines.contains($0) } ?? false
            }
        }
    }

    private var rootList: some View {
        let root = seeded == nil ? seed : Seed()
        return SessionListView(filter: root.machineFilter, pairing: root.pairing, starting: root.starting) { route in
            path.append(route)
        }
    }

    private func openNotification() {
        guard let target = store.pushCenter.takePendingOpen() else { return }
        let route = switch target {
        case let .session(machine, id): Route.session(SessionKey(machine: machine, id: id))
        case .machines: Route.machines
        }
        // A tap pushes rather than popping intervening sessions.
        if path.last != route {
            // Restoring focus on Back can leave the keyboard over a composer
            // whose position in the stack changed while it was covered.
            composerFocus?.wrappedValue = false
            path.append(route)
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    // Inject only the result of a notification tap. The Simulator
    // cannot deliver the real APNs alert that opens this stack.
    @ViewBuilder private var testNotifications: some View {
        if UserDefaults.standard.bool(forKey: "test-push-navigation"), path.isEmpty || path.last?.session != nil {
            HStack {
                ForEach(store.machines, id: \.id) { machine in
                    Button("Notify \(machine.label)") {
                        store.pushCenter.pendingOpen = .simulated(.session(machine: machine.id, id: "s1"))
                    }
                }
                Button("Notify fallback") { store.pushCenter.pendingOpen = .simulated(.machines) }
            }
        }
    }
    #endif

    @ViewBuilder private func screen(_ route: Route) -> some View {
        let seed: Seed = route == seeded ? self.seed : Seed()
        switch route {
        case let .session(key):
            SessionView(key: key, draft: store.draft(for: key, seed: seed), seed: seed)
        case let .agents(key):
            AgentsView(key: key, seed: seed)
        case .machines: MachinesView(pairing: seed.pairing)
        case let .machine(id): MachineView(id: id)
        case let .devices(machine):
            DevicesView(machine: machine, revoking: seed.revoking, pairing: seed.pairDevice)
        }
    }
}
