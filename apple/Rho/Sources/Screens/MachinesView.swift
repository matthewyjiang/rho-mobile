import RhoMobileCore
import SwiftUI

/// The paired machines, each with its connection state, and Pair.
struct MachinesView: View {
    @Environment(Store.self) private var store
    /// The pairing sheet, while it shows.
    @State var pairing: PairView.Start?

    var body: some View {
        List {
            Section {
                ForEach(store.machines) { machine in
                    NavigationLink(value: Route.machine(machine.id)) {
                        MachineRow(machine: machine)
                    }
                }
            }
        }
        .navigationTitle("Machines")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Pair", systemImage: "plus") { pairing = PairView.Start() }
            }
        }
        .overlay {
            if store.machines.isEmpty { PairFirst(pairing: $pairing) }
        }
        .sheet(item: $pairing) { PairView(start: $0) }
    }
}

/// A machine, its address, and how its connection stands.
struct MachineRow: View {
    let machine: MachineSummary
    @ScaledLayout private var layout

    var body: some View {
        HStack(spacing: layout[Space.group]) {
            StateDot(state: machine.state)
            VStack(alignment: .leading, spacing: layout[Row.detail]) {
                Text(machine.label)
                if let line = machine.state.line {
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(machine.state.isFailed ? Color.rhoDanger : .secondary)
                } else {
                    Text(host)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(minHeight: Control.hitArea.points)
        .padding(.vertical, layout[Row.detail])
    }

    private var host: String {
        URL(string: machine.address)?.host() ?? machine.address
    }
}

struct StateDot: View {
    let state: ConnectionState
    @ScaledLayout private var layout

    var body: some View {
        Group {
            switch state {
            case .connected: Image(systemName: "circle.fill").foregroundStyle(Color.rhoSuccess)
            case .connecting, .reconnecting, .stalled: ProgressView().controlSize(.small)
            case .suspended: Image(systemName: "pause.circle").foregroundStyle(.secondary)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.rhoDanger)
            }
        }
        .font(.caption)
        .frame(width: layout[Row.iconColumn])
        .accessibilityHidden(true)
    }
}

/// One machine: its state, notifications, devices, and Remove.
struct MachineView: View {
    let id: String
    @Environment(Store.self) private var store
    @ScaledLayout private var layout
    @State private var removing = false
    @State private var pairing: PairView.Start?

    var body: some View {
        if let machine = store.machine(id) {
            Form {
                Section {
                    LabeledContent("Address") {
                        Text(machine.address).textSelection(.enabled)
                    }
                    #if DEBUG && targetEnvironment(simulator)
                        .accessibilityIdentifier(machine.pushRecord.receipt == .registered && store.pushProblem(for: id) == nil
                            ? "push-recorded" : "machine-address")
                    #endif
                    LabeledContent("Status") {
                        HStack(spacing: layout[Space.compact]) {
                            StateDot(state: machine.state)
                            Text(machine.state.line ?? "Connected")
                        }
                    }
                    switch machine.state {
                    case .failed(.refused(.token)), .failed(.refused(.noToken)):
                        Button("Pair again") {
                            pairing = PairView.Start(expectedAddress: machine.address)
                        }
                        .frame(minHeight: Control.hitArea.points)
                    default: EmptyView()
                    }
                }
                if machine.canPush || machine.pushOn {
                    Section {
                        Toggle("Notifications", isOn: Binding {
                            machine.pushOn
                        } set: { on in
                            store.setPush(on, machine: id)
                        })
                            .frame(minHeight: Control.hitArea.points)
                        if store.pushCenter.notificationsDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                            Link("Settings", destination: settings)
                                .frame(minHeight: Control.hitArea.points)
                        }
                        if let problem = store.pushProblem(for: id) {
                            ProblemLabel(problem)
                        }
                    }
                }
                Section {
                    NavigationLink("Devices", value: Route.devices(machine: id))
                        .frame(minHeight: Control.hitArea.points)
                }
                LinkedJoinSection(machine: machine) {
                    pairing = PairView.Start()
                }
                Section {
                    Button("Remove", role: .destructive) { removing = true }
                        .frame(minHeight: Control.hitArea.points)
                        .confirmationDialog("Remove \(machine.label)?", isPresented: $removing, titleVisibility: .visible) {
                            // Its screens go with it (`AppRoot`).
                            Button("Remove", role: .destructive) { store.remove(machine: id) }
                        }
                }
            }
            .sheet(item: $pairing) { PairView(start: $0) }
            .navigationTitle(machine.label)
            .navigationBarTitleDisplayMode(.inline)
            .task { await store.refreshNotificationPermission() }
        }
    }
}
