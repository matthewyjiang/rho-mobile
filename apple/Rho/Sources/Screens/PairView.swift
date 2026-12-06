import SwiftUI
import VisionKit

/// Pairs this phone with a machine: scan the QR code another paired client
/// shows, or paste its string. Redeeming it is one `POST /pair`.
struct PairView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @State private var code: String
    /// Why the last code paired nothing.
    @State private var refusal: PairRefusal?

    /// What the sheet opens with.
    struct Start: Identifiable {
        let id = UUID()
        var code = ""
        var refusal: PairRefusal?
    }

    init(start: Start = Start()) {
        _code = State(initialValue: start.code)
        _refusal = State(initialValue: start.refusal)
    }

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
                    Button("Pair", systemImage: "checkmark") { store.pair(code) }
                        .disabled(code.isEmpty)
                }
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
                Image(systemName: "viewfinder")
                    .font(.system(size: 160, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.8))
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
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context _: Context) {
        // It starts once on screen; it can't before.
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator _: Coordinator) {
        scanner.stopScanning()
    }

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
