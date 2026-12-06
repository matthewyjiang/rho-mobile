import RhoMobileCore
import SwiftUI

/// The app's top: one navigation stack from the session list, or, in the
/// tab variant, one stack per tab.
struct AppRoot: View {
    let layout: Layout
    /// The state the screen the app opens on starts in.
    private let seed: Seed
    /// That screen: the top of the opening stack, or nil for its root.
    private let seeded: Route?
    /// Each tab's stack; the section variant uses the Sessions one alone.
    @State private var paths: [Tab: [Route]]
    /// The tab variant's selected tab.
    @State private var tab: Tab
    @Environment(Store.self) private var store

    init(layout: Layout, tab: Tab = .sessions, path: [Route] = [], seed: Seed = Seed()) {
        self.layout = layout
        self.seed = seed
        seeded = path.last
        _paths = State(initialValue: [tab: path])
        _tab = State(initialValue: tab)
    }

    enum Tab: Hashable { case sessions, needsYou, machines }

    private func path(_ tab: Tab) -> Binding<[Route]> {
        Binding { paths[tab, default: []] } set: { paths[tab] = $0 }
    }

    var body: some View {
        stacks.tint(.rhoAccent)
    }

    /// The seed for a tab's root, if the app opens on it.
    private func seed(root tab: Tab) -> Seed {
        tab == self.tab && seeded == nil ? seed : Seed()
    }

    private func routes(_ tab: Tab) -> Routes {
        Routes(layout: layout, seed: tab == self.tab ? seed : Seed(), seeded: seeded)
    }

    @ViewBuilder private var stacks: some View {
        switch layout.needsYou {
        case .section:
            NavigationStack(path: path(.sessions)) {
                top(seed(root: .sessions)).withRoutes(routes(.sessions))
            }
        case .tab:
            TabView(selection: $tab) {
                SwiftUI.Tab("Sessions", systemImage: "bubble.left.and.bubble.right", value: Tab.sessions) {
                    NavigationStack(path: path(.sessions)) {
                        top(seed(root: .sessions)).withRoutes(routes(.sessions))
                    }
                }
                SwiftUI.Tab("Needs you", systemImage: "exclamationmark.circle", value: Tab.needsYou) {
                    NavigationStack(path: path(.needsYou)) {
                        SessionListView(layout: layout, only: .needsYou).withRoutes(routes(.needsYou))
                    }
                }
                .badge(store.needsYou())
                SwiftUI.Tab("Machines", systemImage: "desktopcomputer", value: Tab.machines) {
                    NavigationStack(path: path(.machines)) {
                        MachinesView(pairing: seed(root: .machines).pairing).withRoutes(routes(.machines))
                    }
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        }
    }

    @ViewBuilder private func top(_ seed: Seed) -> some View {
        switch layout.machines {
        case .filter:
            SessionListView(layout: layout, filter: seed.machineFilter, pairing: seed.pairing)
        case .above:
            MachinesView(above: true, pairing: seed.pairing)
        }
    }
}

/// The screens a stack's routes open.
struct Routes {
    let layout: Layout
    let seed: Seed
    /// The route the seed is for; every other screen starts empty.
    let seeded: Route?

    @ViewBuilder func screen(_ route: Route) -> some View {
        let seed = route == seeded ? seed : Seed()
        switch route {
        case let .session(key):
            SessionView(key: key, draft: seed.draft, focusComposer: seed.focusComposer, card: seed.card)
        case .machines: MachinesView(pairing: seed.pairing)
        case let .machine(id): MachineView(id: id)
        case let .devices(machine):
            DevicesView(machine: machine, revoking: seed.revoking, pairing: seed.pairDevice)
        case let .machineSessions(id): SessionListView(layout: layout, machine: id)
        case .needsYou: SessionListView(layout: layout, only: .needsYou)
        }
    }
}

extension View {
    func withRoutes(_ routes: Routes) -> some View {
        navigationDestination(for: Route.self) { routes.screen($0) }
    }
}
