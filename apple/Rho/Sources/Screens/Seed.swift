import RhoMobileCore
import SwiftUI

/// The state the screen on top opens in, for previews and the mockup
/// shots; the app leaves it empty. The screen takes its part as `@State`
/// initial values, which apply once, when it is made.
struct Seed {
    /// A sheet that opens over the screen.
    enum Sheet {
        /// Pair, with the code it holds and why it paired nothing.
        case pairMachine(PairView.Start)
        /// Pair a device, with the code it shows or why it has none.
        case pairDevice(PairDeviceSheet.Start)
        /// Start a session or a lead, as set up so far.
        case start(StartView.Setup)
        /// Add a bot, showing the face picker.
        case addBot(BotAddSheet.Start)
    }

    var sheet: Sheet?
    /// The session composer's text, and whether the keyboard is up.
    var draft = ""
    var focusComposer = false
    /// The session composer's attachments, and why one was refused.
    var attachments: [PendingAttachment] = []
    var attachmentProblem: String?
    /// The state each request's card opens in.
    var cards: [InputPrompt: CardState] = [:]
    /// The device whose Revoke is being confirmed.
    var revoking: String?
    var machineFilter: String?
    /// What the session's transcript has open.
    var folds = Folds()
    /// Whether the session's draft is on its way, and why the last send
    /// failed.
    var sending = false
    var problem: String?
    /// The transcript's opening scroll offset, for shots of a long transcript
    /// scrolled up; nil opens its newest rows.
    var transcriptY: CGFloat?
    /// Whether a session's agents show their finished part.
    var finishedOpen = false

    var pairDevice: PairDeviceSheet.Start? {
        if case let .pairDevice(start) = sheet { start } else { nil }
    }

    var pairing: PairView.Start? {
        if case let .pairMachine(start) = sheet { start } else { nil }
    }

    var starting: StartView.Setup? {
        if case let .start(start) = sheet { start } else { nil }
    }

    var addBot: BotAddSheet.Start? {
        if case let .addBot(start) = sheet { start } else { nil }
    }
}
