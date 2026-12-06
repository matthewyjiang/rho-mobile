import RhoMobileCore
import SwiftUI
import UserNotifications

/// The paired machines, each with its connection state, and Pair. With
/// `above`, it is the app's top: a machine opens its sessions.
struct MachinesView: View {
    var above = false
    @Environment(Store.self) private var store
    /// The pairing sheet, while it shows.
    @State var pairing: PairView.Start?

    var body: some View {
        List {
            if above, store.needsYou() > 0 {
                Section {
                    NavigationLink(value: Route.needsYou) {
                        Label {
                            Text("Needs you")
                        } icon: {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(Color.rhoNeedsYou)
                        }
                        .badge(store.needsYou())
                        .frame(minHeight: touchTarget)
                    }
                }
            }
            Section {
                ForEach(store.machines) { machine in
                    NavigationLink(value: above ? Route.machineSessions(machine.id) : Route.machine(machine.id)) {
                        MachineRow(machine: machine, sessions: above ? sessions(machine.id) : nil)
                    }
                }
            }
        }
        .navigationTitle(above ? "Rho" : "Machines")
        .toolbarTitleDisplayMode(above ? .inlineLarge : .automatic)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Pair", systemImage: "plus") { pairing = PairView.Start() }
            }
        }
        .overlay {
            if store.machines.isEmpty {
                ContentUnavailableView {
                    Label("No machines", systemImage: "desktopcomputer")
                } actions: {
                    Button("Pair a machine") { pairing = PairView.Start() }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                }
            }
        }
        .sheet(item: $pairing) { PairView(start: $0) }
    }

    private func sessions(_ machine: String) -> Int {
        store.rows.count { $0.machine == machine }
    }
}

/// A machine, its address, and how its connection stands.
struct MachineRow: View {
    let machine: MachineSummary
    /// How many sessions it has, where the machines sit above the list.
    var sessions: Int?

    var body: some View {
        HStack(spacing: 12) {
            StateDot(state: machine.state)
            VStack(alignment: .leading, spacing: 2) {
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
        .badge(sessions ?? 0)
        .frame(minHeight: touchTarget)
        .padding(.vertical, 2)
    }

    private var host: String {
        URL(string: machine.address)?.host() ?? machine.address
    }
}

struct StateDot: View {
    let state: ConnectionState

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
        .frame(width: 22)
        .accessibilityHidden(true)
    }
}

/// One machine: its state, notifications, devices, and Remove.
struct MachineView: View {
    let id: String
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false

    var body: some View {
        if let machine = store.machine(id) {
            Form {
                Section {
                    LabeledContent("Address", value: machine.address)
                    LabeledContent("Status") {
                        HStack(spacing: 6) {
                            StateDot(state: machine.state)
                            Text(machine.state.line ?? "Connected")
                        }
                    }
                }
                if machine.canPush {
                    Section {
                        Toggle("Notifications", isOn: Binding { machine.pushOn } set: { on in
                            store.setPush(on, machine: id)
                            // iOS asks once, the first time any is turned on.
                            if on { Task { await askForNotifications() } }
                        })
                            .frame(minHeight: touchTarget)
                    }
                }
                Section {
                    NavigationLink("Devices", value: Route.devices(machine: id))
                        .frame(minHeight: touchTarget)
                }
                Section {
                    Button("Remove", role: .destructive) { removing = true }
                        .frame(minHeight: touchTarget)
                        .confirmationDialog("Remove \(machine.label)?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) {
                                dismiss()
                                store.remove(machine: id)
                            }
                        }
                }
            }
            .navigationTitle(machine.label)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Asks iOS to let the app notify. iOS shows its prompt the first time
/// only; later calls answer at once.
func askForNotifications() async {
    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
}
