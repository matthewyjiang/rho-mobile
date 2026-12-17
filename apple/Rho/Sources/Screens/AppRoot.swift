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

    @Binding private var appearance: AppAppearance

    init(appearance: Binding<AppAppearance>, path: [Route] = [], seed: Seed = Seed()) {
        _appearance = appearance
        self.seed = seed
        seeded = path.last
        _path = State(initialValue: path)
    }

    var body: some View {
        NavigationStack(path: $path) {
            let root = seeded == nil ? seed : Seed()
            SessionListView(filter: root.machineFilter, pairing: root.pairing, starting: root.starting) { path.append($0) }
                .navigationDestination(for: Route.self) { route in
                    screen(route, seed: route == seeded ? seed : Seed())
                }
        }
        // The sessions the stack shows are followed, however deep: one
        // stays followed under a screen pushed over it. The top one is on
        // screen.
        .onChange(of: path, initial: true) {
            store.follow(Set(path.compactMap(\.session)), onScreen: path.last?.seen)
        }
        // A machine removed, or revoked here, takes its screens with it.
        .onChange(of: store.machines.map(\.id)) { _, machines in
            if let gone = path.firstIndex(where: { $0.machine.map { !machines.contains($0) } ?? false }) {
                path.removeSubrange(gone...)
            }
        }
        // Over the whole stack: the row that moved may be gone by then.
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
        .preferredColorScheme(appearance.scheme)
    }

    @ViewBuilder private func screen(_ route: Route, seed: Seed) -> some View {
        switch route {
        case let .session(key):
            SessionView(key: key, seed: seed)
        case let .agents(key):
            AgentsView(key: key, seed: seed)
        case .settings: SettingsView(appearance: $appearance)
        case .machines: MachinesView(pairing: seed.pairing)
        case let .machine(id): MachineView(id: id)
        case let .devices(machine):
            DevicesView(machine: machine, revoking: seed.revoking, pairing: seed.pairDevice)
        }
    }
}

enum AppAppearance: String, CaseIterable {
    case system, light, dark

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }
}

private struct SettingsView: View {
    @Binding var appearance: AppAppearance
    @Environment(Store.self) private var store
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledLayout private var layout

    var body: some View {
        List {
            Section("Appearance") {
                ForEach(AppAppearance.allCases, id: \.self) { choice in
                    Button {
                        appearance = choice
                    } label: {
                        HStack {
                            Label {
                                Text(choice.rawValue.capitalized)
                                    .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                if !textSize.isAccessibilitySize { Image(systemName: choice.symbol) }
                            }
                            Spacer()
                            if appearance == choice {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: Control.hitArea.points)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(appearance == choice ? .isSelected : [])
                }
            }
            Section {
                NavigationLink(value: Route.machines) {
                    Label {
                        VStack(alignment: .leading, spacing: layout[Row.detail]) {
                            Text("Machines")
                            Text(connectionSummary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        if !textSize.isAccessibilitySize { Image(systemName: "desktopcomputer") }
                    }
                    .frame(minHeight: Control.hitArea.points)
                }
                .accessibilityLabel("Machines")
                .accessibilityValue(connectionSummary)
            } footer: {
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    Text("Rho \(version) (\(build))")
                }
            }
        }
        .listStyle(.insetGrouped)
        .lineLimit(nil)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var connectionSummary: String {
        let machines = store.machines
        guard !machines.isEmpty else { return "None paired" }
        let connected = machines.count { $0.state.isConnected }
        return "\(connected) of \(machines.count) connected"
    }
}
