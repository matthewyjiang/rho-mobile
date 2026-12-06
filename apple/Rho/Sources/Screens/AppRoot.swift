import RhoMobileCore
import SwiftUI

/// The app's top: one navigation stack from the session list, or, in the
/// tab variant, one stack per tab.
struct AppRoot: View {
    let layout: Layout
    var seed = Seed()
    /// Each tab's stack; the section variant uses the Sessions one alone.
    @State var paths: [Tab: [Route]] = [:]
    /// The tab variant's selected tab.
    @State var tab: Tab = .sessions
    @Environment(Store.self) private var store

    enum Tab: Hashable { case sessions, needsYou, machines }

    private func path(_ tab: Tab) -> Binding<[Route]> {
        Binding { paths[tab, default: []] } set: { paths[tab] = $0 }
    }

    var body: some View {
        stacks.tint(.rhoAccent)
    }

    @ViewBuilder private var stacks: some View {
        switch layout.needsYou {
        case .section:
            NavigationStack(path: path(.sessions)) {
                top.withRoutes(layout, seed)
            }
        case .tab:
            TabView(selection: $tab) {
                SwiftUI.Tab("Sessions", systemImage: "bubble.left.and.bubble.right", value: Tab.sessions) {
                    NavigationStack(path: path(.sessions)) {
                        top.withRoutes(layout, seed)
                    }
                }
                SwiftUI.Tab("Needs you", systemImage: "exclamationmark.circle", value: Tab.needsYou) {
                    NavigationStack(path: path(.needsYou)) {
                        SessionListView(layout: layout, only: .needsYou).withRoutes(layout, seed)
                    }
                }
                .badge(store.needsYou())
                SwiftUI.Tab("Machines", systemImage: "desktopcomputer", value: Tab.machines) {
                    NavigationStack(path: path(.machines)) {
                        MachinesView(pairing: seed.sheet == .pairMachine, pairCode: seed.pairCode, pairRefusal: seed.pairRefusal).withRoutes(layout, seed)
                    }
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        }
    }

    @ViewBuilder private var top: some View {
        switch layout.machines {
        case .filter:
            SessionListView(layout: layout, filter: seed.machineFilter, pairing: seed.sheet == .pairMachine, pairCode: seed.pairCode, pairRefusal: seed.pairRefusal)
        case .above:
            MachinesView(above: true, pairing: seed.sheet == .pairMachine, pairCode: seed.pairCode, pairRefusal: seed.pairRefusal)
        }
    }
}

extension View {
    /// The screens a stack's routes open, in the state `seed` gives them.
    func withRoutes(_ layout: Layout, _ seed: Seed) -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case let .session(key): SessionView(key: key, seed: seed)
            case .machines: MachinesView(pairing: seed.sheet == .pairMachine, pairCode: seed.pairCode, pairRefusal: seed.pairRefusal)
            case let .machine(id): MachineView(id: id, turnOnPush: seed.turnOnNotifications)
            case let .devices(machine):
                DevicesView(machine: machine, revoking: seed.revoking, pairing: seed.sheet == .pairDevice)
            case let .machineSessions(id): SessionListView(layout: layout, machine: id)
            case .needsYou: SessionListView(layout: layout, only: .needsYou)
            }
        }
    }
}
