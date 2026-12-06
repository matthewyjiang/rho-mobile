import RhoMobileCore
import SwiftUI

/// The app's top: one navigation stack from the session list, or, in the
/// tab variant, one stack per tab.
struct AppRoot: View {
    let layout: Layout
    @State var path: [Route] = []
    /// The tab variant's selected tab.
    @State var tab: Tab = .sessions
    @Environment(Store.self) private var store

    enum Tab: Hashable { case sessions, needsYou, machines }

    var body: some View {
        stacks.tint(.rhoAccent)
    }

    @ViewBuilder private var stacks: some View {
        switch layout.needsYou {
        case .section:
            NavigationStack(path: $path) {
                top.withRoutes(layout)
            }
        case .tab:
            TabView(selection: $tab) {
                SwiftUI.Tab("Sessions", systemImage: "bubble.left.and.bubble.right", value: Tab.sessions) {
                    NavigationStack(path: tab == .sessions ? $path : .constant([])) {
                        top.withRoutes(layout)
                    }
                }
                SwiftUI.Tab("Needs you", systemImage: "exclamationmark.circle", value: Tab.needsYou) {
                    NavigationStack(path: tab == .needsYou ? $path : .constant([])) {
                        SessionListView(layout: layout, only: .needsYou).withRoutes(layout)
                    }
                }
                .badge(store.needsYou())
                SwiftUI.Tab("Machines", systemImage: "desktopcomputer", value: Tab.machines) {
                    NavigationStack(path: tab == .machines ? $path : .constant([])) {
                        MachinesView().withRoutes(layout)
                    }
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        }
    }

    @ViewBuilder private var top: some View {
        switch layout.machines {
        case .filter: SessionListView(layout: layout)
        case .above: MachinesView(above: true)
        }
    }
}

extension View {
    /// The screens a stack's routes open.
    func withRoutes(_ layout: Layout) -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case let .session(machine, id): SessionView(key: SessionKey(machine: machine, id: id))
            case .machines: MachinesView()
            case let .machine(id): MachineView(id: id)
            case let .devices(machine): DevicesView(machine: machine)
            case let .machineSessions(id): SessionListView(layout: layout, machine: id)
            case .needsYou: SessionListView(layout: layout, only: .needsYou)
            }
        }
    }
}
