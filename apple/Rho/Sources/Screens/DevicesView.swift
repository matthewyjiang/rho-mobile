import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

/// The devices paired with one machine, each with Revoke, and "Pair a
/// device", which mints a one-time code for another.
struct DevicesView: View {
    let machine: String
    @Environment(Store.self) private var store
    /// The device whose Revoke is being confirmed, by name.
    @State var revoking: String?
    @State var pairing = false

    var body: some View {
        List {
            Section {
                ForEach(store.devices[machine] ?? []) { device in
                    HStack {
                        DeviceRow(device: device, lastSeen: device.lastSeen.map(store.ago))
                        Spacer()
                        if !device.isThisDevice {
                            Button("Revoke", role: .destructive) { revoking = device.name }
                                .buttonStyle(.borderless)
                                .frame(minHeight: touchTarget)
                        }
                    }
                }
            }
            Section {
                Button("Pair a device", systemImage: "qrcode") { pairing = true }
                    .frame(minHeight: touchTarget)
            }
        }
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Revoke \(revoking ?? "")?",
            isPresented: Binding { revoking != nil } set: { if !$0 { revoking = nil } },
            titleVisibility: .visible,
            presenting: revoking
        ) { device in
            Button("Revoke", role: .destructive) { store.revoke(device, on: machine) }
        }
        .sheet(isPresented: $pairing) {
            PairDeviceSheet(machine: store.machine(machine)?.label ?? machine, code: store.pairings[machine], now: store.now)
                .presentationDetents([.large])
        }
    }
}

private struct DeviceRow: View {
    let device: PairedDevice
    let lastSeen: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.name)
                    if device.isThisDevice {
                        Text("This device")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.fill.tertiary, in: .capsule)
                            .foregroundStyle(.secondary)
                    }
                }
                Group {
                    if device.connected {
                        Text("Connected")
                    } else if let lastSeen {
                        Text("Seen \(lastSeen) ago")
                    } else {
                        Text("Never connected")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: touchTarget)
        .padding(.vertical, 2)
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

/// The QR code and the string for a new device to pair with, and when they
/// expire.
struct PairDeviceSheet: View {
    let machine: String
    let code: PairingCode?
    /// The clock the code's expiry counts from.
    let now: Date
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let code {
                        QRCode(text: code.pairing)
                            .frame(maxWidth: 280)
                            .padding(16)
                            .background(.white, in: .rect(cornerRadius: 22))
                        // No text selection: the system's Copy would skip
                        // the local-only, expiring copy below.
                        Text(code.pairing)
                            .font(.footnote.monospaced())
                            .lineLimit(3)
                            .truncationMode(.middle)
                            .multilineTextAlignment(.center)
                        HStack {
                            ShareLink(item: code.pairing) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.glass)
                            Button("Copy", systemImage: "doc.on.doc") {
                                // The code is a secret until redeemed: keep it
                                // off other devices, and gone once it expires.
                                UIPasteboard.general.setItems(
                                    [[UTType.plainText.identifier: code.pairing]],
                                    options: [
                                        .localOnly: true,
                                        .expirationDate: Date(timeIntervalSince1970: TimeInterval(code.expiresAt)),
                                    ]
                                )
                            }
                            .buttonStyle(.glassProminent)
                        }
                        .controlSize(.large)
                        Text("Expires in \(Duration.seconds(max(0, code.expiresAt - Int64(now.timeIntervalSince1970))), format: .time(pattern: .minuteSecond))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        ProgressView().padding(80)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Pair a device")
            .navigationSubtitle(machine)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }
}

/// A QR code of `text`, drawn crisp at any size.
struct QRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .accessibilityLabel("QR code")
        }
    }

    static func image(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
