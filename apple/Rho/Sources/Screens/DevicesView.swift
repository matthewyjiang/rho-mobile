import RhoMobileCore
import SwiftUI

/// The devices paired with one machine, each with Revoke, and "Pair a
/// device", which mints a one-time code for another. Revoking this device
/// removes the machine here too.
struct DevicesView: View {
    let machine: String
    @Environment(Store.self) private var store
    /// The device whose Revoke is being confirmed, by name.
    @State var revoking: String?
    /// The "Pair a device" sheet, while it shows.
    @State var pairing: PairDeviceSheet.Start?
    /// The devices whose revoke is on its way, by name.
    @State private var sending: Set<String> = []
    @ScaledLayout private var layout

    var body: some View {
        let list = store.devices[machine]
        List {
            Section {
                ForEach(list?.devices ?? [], id: \.name) { device in
                    // At accessibility sizes, Revoke goes under the device.
                    StackAtAccessibilitySizes(VStackLayout(alignment: .leading, spacing: layout[Space.part]), else: HStackLayout()) {
                        // Its ages count on as the minutes pass; the mockups' clock stands still.
                        TimelineView(.everyMinute) { context in
                            DeviceRow(device: device, now: store.clock ?? context.date)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if sending.contains(device.name) {
                            ProgressView()
                                .frame(minHeight: Control.hitArea.points)
                        } else {
                            Button("Revoke", role: .destructive) { revoking = device.name }
                                .buttonStyle(.borderless)
                                .frame(minHeight: Control.hitArea.points)
                                .accessibilityLabel(device.thisDevice ? "Revoke this device" : "Revoke \(device.name)")
                        }
                    }
                }
            } footer: {
                if let list, !list.revokesOnTheBridge || list.problem != nil {
                    VStack(alignment: .leading, spacing: layout[Space.compact]) {
                        if !list.revokesOnTheBridge {
                            ProblemLabel("Rho there may still let a revoked device in. Update rho there.")
                        }
                        if let problem = list.problem {
                            ProblemLabel(problem.sentence)
                        }
                    }
                }
            }
            Section {
                Button("Pair a device", systemImage: "qrcode") { pairing = PairDeviceSheet.Start() }
                    .frame(minHeight: Control.hitArea.points)
            }
        }
        .overlay {
            if list == nil { ProgressView() }
        }
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
        // Read when the screen opens, and again whenever the machine connects.
        .task(id: store.machine(machine)?.state.isConnected) { await store.loadDevices(of: machine) }
        .refreshable { await store.loadDevices(of: machine) }
        .confirmationDialog(
            title(revoking),
            isPresented: Binding { revoking != nil } set: { if !$0 { revoking = nil } },
            titleVisibility: .visible,
            presenting: revoking.flatMap { device(named: $0) }
        ) { device in
            Button(device.thisDevice ? "Revoke and Remove \(label)" : "Revoke", role: .destructive) {
                revoke(device)
            }
        }
        .sheet(item: $pairing, onDismiss: { Task { await store.loadDevices(of: machine) } }) { start in
            PairDeviceSheet(machine: machine, start: start)
                .presentationDetents([.large])
        }
    }

    private var label: String {
        store.machine(machine)?.label ?? machine
    }

    private func device(named name: String) -> PairedDevice? {
        store.devices[machine]?.devices.first { $0.name == name }
    }

    private func title(_ name: String?) -> String {
        guard let name else { return "" }
        return device(named: name)?.thisDevice == true ? "Revoke this device?" : "Revoke \(name)?"
    }

    private func revoke(_ device: PairedDevice) {
        sending.insert(device.name)
        Task {
            await store.revoke(device, on: machine)
            sending.remove(device.name)
        }
    }
}

private struct DeviceRow: View {
    let device: PairedDevice
    /// The time the row's ages count to.
    let now: Date
    @ScaledLayout private var layout

    var body: some View {
        HStack(spacing: layout[Space.group]) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: layout[Row.deviceIconColumn])
                .accessibilityLabel(device.platform ?? "")
                .accessibilityHidden(device.platform == nil)
            VStack(alignment: .leading, spacing: layout[Row.detail]) {
                // At accessibility sizes, "This device" goes under the name.
                StackAtAccessibilitySizes(VStackLayout(alignment: .leading, spacing: layout[Row.detail]), else: HStackLayout(spacing: layout[Space.compact])) {
                    Text(device.name)
                    if device.thisDevice {
                        Text("This device")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, layout[Pill.padX])
                            .padding(.vertical, layout[Pill.padY])
                            .background(.fill.tertiary, in: .capsule)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: Control.hitArea.points)
        .padding(.vertical, layout[Row.detail])
    }

    /// Whether it is connected, or when it last was, and when it paired.
    private var status: String {
        let seen = if device.connected {
            "Connected"
        } else if let lastSeen = device.lastSeen {
            "Seen \(shortAge(lastSeen, now: now)) ago"
        } else {
            "Never connected"
        }
        guard let pairedAt = device.pairedAt else { return seen }
        return "\(seen) · paired \(shortAge(pairedAt, now: now)) ago"
    }

    private var symbol: String {
        switch device.platform {
        case "ios": "iphone"
        case "ipados": "ipad"
        case "macos": "laptopcomputer"
        case "android": "smartphone"
        default: "desktopcomputer"
        }
    }
}

/// Lays out its content `stacked` at accessibility sizes, else `inline`,
/// as when a row's trailing parts go under it.
private struct StackAtAccessibilitySizes<Content: View>: View {
    let stacked: AnyLayout
    let inline: AnyLayout
    let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ stacked: some Layout, else inline: some Layout, @ViewBuilder content: () -> Content) {
        self.stacked = AnyLayout(stacked)
        self.inline = AnyLayout(inline)
        self.content = content()
    }

    var body: some View {
        (typeSize.isAccessibilitySize ? stacked : inline) { content }
    }
}
