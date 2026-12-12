import RhoMobileCore
import SwiftUI
import VisionKit

/// Pairs this phone with a machine: scan the QR code another paired client
/// shows, or paste its string. The core reads it: a version-1 string
/// carries the bridge's token; a version-2 one's code is redeemed with one
/// `POST /pair`. A scanned code pairs at once, as Pair does a pasted one.
struct PairView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @State private var code: String
    /// Why the last code kept no machine.
    @State private var problem: PairProblem?
    /// Whether a code is being paired.
    @State private var pairing: Bool

    /// What the sheet opens with.
    struct Start: Identifiable {
        let id = UUID()
        var code = ""
        var problem: PairProblem?
        var pairing = false
    }

    init(start: Start = Start()) {
        _code = State(initialValue: start.code)
        _problem = State(initialValue: start.problem)
        _pairing = State(initialValue: start.pairing)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Scanner { pair($0) }
                        .aspectRatio(PairLayout.scannerAspectRatio, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: Radius.card.points))
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    HStack {
                        TextField("rho_pair_…", text: $code)
                            .accessibilityLabel("Pairing code")
                            .font(.body.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .onSubmit { pair(code) }
                        PasteButton(payloadType: String.self) { strings in
                            code = strings.first ?? ""
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                    }
                    .frame(minHeight: Control.hitArea.points)
                    .disabled(pairing)
                } footer: {
                    if let problem {
                        ProblemLabel(problem.line)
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
                    if pairing {
                        ProgressView()
                    } else {
                        Button("Pair", systemImage: "checkmark") { pair(code) }
                            .accessibilityIdentifier("pair-submit")
                            .disabled(code.isEmpty)
                    }
                }
            }
        }
    }

    /// Pairs `text`, typed, pasted or scanned: the sheet closes once the
    /// machine is kept, or says why it isn't.
    private func pair(_ text: String) {
        guard !pairing, !text.isEmpty else { return }
        code = text
        problem = nil
        pairing = true
        Task {
            defer { pairing = false }
            do throws(PairProblem) {
                try await store.pair(text, deviceName: UIDevice.current.name)
                dismiss()
            } catch {
                problem = error
            }
        }
    }
}

/// What a list of machines or their sessions shows with no machine paired:
/// the system's empty state, which opens Pair.
struct PairFirst: View {
    @Binding var pairing: PairView.Start?
    @ScaledLayout private var layout

    var body: some View {
        ContentUnavailableView {
            Label("No machines", systemImage: "desktopcomputer")
        } actions: {
            Button("Pair a machine") { pairing = PairView.Start() }
                .buttonStyle(.glassProminent)
                // The view makes its actions small; a regular one is the
                // size of the system's buttons elsewhere.
                .controlSize(.regular)
        }
    }
}

extension PairProblem {
    /// The one line the pairing sheet says.
    var line: String {
        switch self {
        case let .refused(failure): failure.line
        case let .notKept(why): "Couldn't save the machine: \(why)"
        }
    }
}

extension PairFailure {
    /// What the pairing sheet says of it.
    var line: String {
        switch self {
        case .NotPairing: "Not a pairing code."
        case .Newer: "This code needs a newer app."
        case .Damaged: "This code is damaged. Copy all of it."
        case .TokenAlone: "This is a token. Paste the whole pairing code."
        case .Expired: "This code expired. Make a new one."
        case .Used: "This code was already used. Make a new one."
        case .TooOld: "Rho there is too old to pair by code. Update it."
        case let .Refused(refusal): refusal.line
        // rho-ui-core's words, which say what failed.
        case let .Failed(why): why.sentence
        }
    }
}

/// The camera, reading QR codes, where the device has one; a frame where
/// it hasn't, as in the Simulator.
private struct Scanner: View {
    let found: (String) -> Void
    @ScaledLayout private var layout

    var body: some View {
        if DataScannerViewController.isSupported {
            CameraScanner(found: found)
        } else {
            ZStack {
                Rectangle().fill(.black)
                Image(systemName: "viewfinder")
                    .font(.system(size: layout[PairLayout.scannerGlyph], weight: .ultraLight))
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
