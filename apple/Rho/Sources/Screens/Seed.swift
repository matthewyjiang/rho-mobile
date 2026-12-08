import SwiftUI

/// The state the screen on top opens in, for previews and the mockup
/// shots; the app leaves it empty. The screen takes its part as `@State`
/// initial values, which apply once, when it is made.
struct Seed {
    /// A sheet that opens over the screen.
    enum Sheet {
        /// Pair, with the code it holds and why it paired nothing.
        case pairMachine(PairView.Start)
        case pairDevice
    }

    var sheet: Sheet?
    /// The session composer's text, and whether the keyboard is up.
    var draft = ""
    var focusComposer = false
    var card: CardSeed?
    /// The device whose Revoke is being confirmed.
    var revoking: String?
    var machineFilter: String?
    /// What the session's transcript has open.
    var folds = Folds()
    /// Whether the session's draft is on its way, and why the last send
    /// failed.
    var sending = false
    var problem: String?

    var pairDevice: Bool {
        if case .pairDevice = sheet { true } else { false }
    }

    var pairing: PairView.Start? {
        if case let .pairMachine(start) = sheet { start } else { nil }
    }
}

/// How one request's card opens: what its text box holds, and whether its
/// questions sheet is up.
struct CardSeed {
    /// The request, as `InputPrompt.id` names it.
    let input: UInt64
    var text = ""
    var questionsOpen = false
    /// Whether the reason for the answer it goes with is open, waiting for
    /// its confirm.
    var reasonOpen = false
}
