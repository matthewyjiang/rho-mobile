import RhoMobileCore
import SwiftUI

/// The app's top: one navigation stack from the session list.
struct AppRoot: View {
    @Environment(Store.self) private var store
    /// The state the screen the app opens on starts in.
    private let seed: Seed
    /// That screen: the top of the opening stack, or nil for its root.
    private let seeded: Route?
    @State private var path: [Route]

    init(path: [Route] = [], seed: Seed = Seed()) {
        self.seed = seed
        seeded = path.last
        _path = State(initialValue: path)
    }

    var body: some View {
        NavigationStack(path: $path) {
            let root = seeded == nil ? seed : Seed()
            SessionListView(filter: root.machineFilter, pairing: root.pairing)
                .navigationDestination(for: Route.self) { route in
                    screen(route, seed: route == seeded ? seed : Seed())
                }
        }
        // A machine removed, or revoked here, takes its screens with it.
        .onChange(of: store.machines.map(\.id)) { _, machines in
            if let gone = path.firstIndex(where: { $0.machine.map { !machines.contains($0) } ?? false }) {
                path.removeSubrange(gone...)
            }
        }
        .tint(.rhoAccent)
    }

    @ViewBuilder private func screen(_ route: Route, seed: Seed) -> some View {
        switch route {
        case let .session(key):
            SessionView(key: key, seed: seed)
        case .machines: MachinesView(pairing: seed.pairing)
        case let .machine(id): MachineView(id: id)
        case let .devices(machine):
            DevicesView(machine: machine, revoking: seed.revoking, pairing: seed.pairDevice)
        }
    }
}
