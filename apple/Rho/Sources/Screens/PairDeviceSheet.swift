import CoreImage.CIFilterBuiltins
import RhoMobileCore
import SwiftUI
import UniformTypeIdentifiers

/// The QR code and the string for a new device to pair with, minted when
/// the sheet opens, and how long they stay good: once expired, a new one.
/// The code lives only while the sheet shows.
struct PairDeviceSheet: View {
    /// Where its code stands.
    enum Mint {
        case minting
        case shown(PairingCode)
        /// Why minting failed.
        case failed(String)
    }

    /// What the sheet opens with: the app's mints a code; the mockups'
    /// start further on.
    struct Start: Identifiable {
        let id = UUID()
        var mint = Mint.minting
    }

    let machine: String
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var mint: Mint
    @State private var copyReceipt: UUID?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledLayout private var layout

    init(machine: String, start: Start) {
        self.machine = machine
        _mint = State(initialValue: start.mint)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: layout[PairLayout.section]) {
                    switch mint {
                    case .minting:
                        ProgressView().padding(PairLayout.mintingPadding.points)
                    case let .shown(code):
                        // The mockups' clock stands still; the app's ticks.
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let left = code.expiresAt - Int64((store.clock ?? context.date).timeIntervalSince1970)
                            if left > 0 {
                                codeView(code, left: left)
                            } else {
                                again("Code expired", systemImage: "clock.badge.xmark")
                            }
                        }
                    case let .failed(problem):
                        again("Can't pair a device", systemImage: "exclamationmark.triangle", problem: problem)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Pair a device")
            .navigationSubtitle(store.machine(machine)?.label ?? machine)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .task {
            if case .minting = mint { await mintCode() }
        }
    }

    @ViewBuilder private func codeView(_ code: PairingCode, left: Int64) -> some View {
        QRCode(text: code.pairing)
            .frame(maxWidth: PairLayout.qrMaxWidth.points)
            .padding()
            .background(.white, in: .rect(cornerRadius: Radius.card.points))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card.points)
                    .strokeBorder(Color(uiColor: .separator), lineWidth: Stroke.hairline.points)
            }
        // No text selection: the system's Copy would skip the local-only,
        // expiring copy below. Share sends it where the user picks, as to
        // the new device: that copy leaves the phone, as the user chose.
        Text(code.pairing)
            .font(.footnote.monospaced())
            .lineLimit(3)
            .truncationMode(.middle)
            .multilineTextAlignment(.center)
            .accessibilityIdentifier("Pairing string")
        let actions = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        actions {
            ShareLink(item: code.pairing) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.glass)
            Button(copyReceipt == nil ? "Copy" : "Copied", systemImage: copyReceipt == nil ? "doc.on.doc" : "checkmark") {
                // The code is a secret until redeemed: keep it off other
                // devices, and gone once it expires.
                UIPasteboard.general.setItems(
                    [[UTType.utf8PlainText.identifier: code.pairing]],
                    options: [
                        .localOnly: true,
                        .expirationDate: Date(timeIntervalSince1970: TimeInterval(code.expiresAt)),
                    ]
                )
                copyReceipt = UUID()
            }
            .buttonStyle(.glassProminent)
            .sensoryFeedback(.success, trigger: copyReceipt) { _, receipt in receipt != nil }
            .task(id: copyReceipt) {
                guard copyReceipt != nil else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copyReceipt = nil }
            }
        }
        .controlSize(.large)
        Text("Expires in \(Duration.seconds(left), format: .time(pattern: .minuteSecond))")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    /// Why there is no code to show, and a button that mints a new one.
    private func again(_ title: String, systemImage: String, problem: String? = nil) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let problem { Text(problem.sentence) }
        } actions: {
            Button("New Code", systemImage: "arrow.clockwise") {
                // Minting at once, so a second tap finds no button.
                copyReceipt = nil
                mint = .minting
                Task { await mintCode() }
            }
            .buttonStyle(.glassProminent)
            // The view makes its actions small; a regular one is the size
            // of the system's buttons elsewhere.
            .controlSize(.regular)
            // The view sets its actions under a description; with none,
            // they sat on the title.
            .padding(.top, problem == nil ? layout[Space.sibling] : Space.joined.points)
        }
    }

    /// Mints a code, the sheet showing `.minting` meanwhile.
    private func mintCode() async {
        do {
            mint = try await .shown(store.pairDevice(on: machine))
        } catch {
            mint = .failed(store.words(of: error))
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
