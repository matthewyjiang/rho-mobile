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

    @Binding private var appearance: AppAppearance

    init(appearance: Binding<AppAppearance>, path: [Route] = [], seed: Seed = Seed()) {
        _appearance = appearance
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
        .preferredColorScheme(appearance.scheme)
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
        case .settings: SettingsView(appearance: $appearance)
        case .bot: BotView(addSheet: seed.addBot) { path.append($0) }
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
                NavigationLink(value: Route.bot) {
                    Label {
                        VStack(alignment: .leading, spacing: layout[Row.detail]) {
                            Text("Bot")
                            Text(verbatim: botSummary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        if !textSize.isAccessibilitySize { Image(systemName: "bubble.left.and.text.bubble.right") }
                    }
                    .frame(minHeight: Control.hitArea.points)
                }
                .accessibilityLabel("Bot")
                .accessibilityValue(botSummary)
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

    private var botSummary: String {
        let present = store.bots.compactMap { entry -> String? in
            if case let .present(bot) = entry.listing { return bot.name }
            return nil
        }
        if present.count == 1, let name = present.first { return name }
        if present.count > 1 { return "\(present.count) bots" }
        return "None"
    }
}
