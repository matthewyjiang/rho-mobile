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
    private let expectedAddress: String?
    @State private var code: String
    /// Why the last code kept no machine.
    @State private var problem: PairProblem?
    /// Whether a code is being paired.
    @State private var pairing: Bool

    @State private var scannerFailed = false

    private var canScan: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable && !scannerFailed
    }

    /// What the sheet opens with.
    struct Start: Identifiable {
        let id = UUID()
        var expectedAddress: String?
        var code = ""
        var problem: PairProblem?
        var pairing = false
    }

    init(start: Start = Start()) {
        expectedAddress = start.expectedAddress
        _code = State(initialValue: start.code)
        _problem = State(initialValue: start.problem)
        _pairing = State(initialValue: start.pairing)
    }

    var body: some View {
        NavigationStack {
            Form {
                if canScan {
                    Section {
                        CameraScanner(found: pair, unavailable: { scannerFailed = true })
                            .aspectRatio(PairLayout.scannerAspectRatio, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: Radius.card.points))
                            .listRowInsets(EdgeInsets())
                    }
                } else {
                    Label("Camera unavailable", systemImage: "camera.fill.badge.ellipsis")
                        .foregroundStyle(.secondary)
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
                            code = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            problem = nil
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
                            .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    /// Pairs `text`, typed, pasted or scanned: the sheet closes once the
    /// machine is kept, or says why it isn't.
    private func pair(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pairing, !text.isEmpty else { return }
        // Reject a different bridge before spending its code or replacing its pairing.
        if let expectedAddress {
            do {
                guard try pairingAddress(paste: text) == expectedAddress else {
                    problem = .refused(.Failed(message: "Use a pairing code for this machine."))
                    return
                }
            } catch {
                problem = .refused(error as? PairFailure ?? .NotPairing)
                return
            }
        }
        code = text
        problem = nil
        pairing = true
        Task {
            defer { pairing = false }
            do throws(PairProblem) {
                try await store.pair(text, deviceName: UIDevice.current.name)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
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

private struct CameraScanner: UIViewControllerRepresentable {
    let found: (String) -> Void
    let unavailable: () -> Void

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
        guard !scanner.isScanning else { return }
        do { try scanner.startScanning() } catch {
            Task { @MainActor in unavailable() }
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator _: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found, unavailable: unavailable) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        let unavailable: () -> Void

        init(found: @escaping (String) -> Void, unavailable: @escaping () -> Void) {
            self.found = found
            self.unavailable = unavailable
        }

        func dataScanner(_: DataScannerViewController, becameUnavailableWithError _: DataScannerViewController.ScanningUnavailable) {
            unavailable()
        }

        func dataScanner(_: DataScannerViewController, didAdd items: [RecognizedItem], allItems _: [RecognizedItem]) {
            for case let .barcode(code) in items {
                if let text = code.payloadStringValue { found(text) }
            }
        }
    }
}
