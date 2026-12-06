import SwiftUI
import VisionKit

/// Pairs this phone with a machine: scan the QR code another paired client
/// shows, or paste its string. Redeeming it is one `POST /pair`.
struct PairView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.seed) private var seed
    @State private var code = ""
    @State private var refusal: PairRefusal?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Scanner { code = $0 }
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 22))
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    HStack {
                        TextField("rho_pair_2_…", text: $code)
                            .font(.body.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .lineLimit(1)
                            .truncationMode(.middle)
                        PasteButton(payloadType: String.self) { strings in
                            code = strings.first ?? ""
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                    }
                    .frame(minHeight: touchTarget)
                } footer: {
                    if let refusal {
                        Label(refusal.line, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.rhoDanger)
                            .font(.subheadline)
                    }
                }
            }
            .navigationTitle("Pair a machine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Pair", systemImage: "checkmark") {}
                        .disabled(code.isEmpty)
                }
            }
            .onAppear {
                code = seed.draft
                refusal = seed.pairRefusal
            }
        }
    }
}

/// The camera, reading QR codes, where the device has one; a frame where
/// it hasn't, as in the Simulator.
private struct Scanner: View {
    let found: (String) -> Void

    var body: some View {
        if DataScannerViewController.isSupported {
            CameraScanner(found: found)
        } else {
            ZStack {
                Rectangle().fill(.black)
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(.white.opacity(0.85), style: StrokeStyle(lineWidth: 4, dash: [44, 1000], dashPhase: 22))
                    .padding(64)
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .accessibilityLabel("Camera")
        }
    }
}

private struct CameraScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_: DataScannerViewController, context _: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_: DataScannerViewController, didAdd items: [RecognizedItem], allItems _: [RecognizedItem]) {
            for case let .barcode(code) in items {
                if let text = code.payloadStringValue { found(text) }
            }
        }
    }
}
