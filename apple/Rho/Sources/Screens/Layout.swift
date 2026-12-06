import SwiftUI

/// The two choices the mockups put to the user. Once picked, the loser and
/// this type go.
struct Layout: Hashable {
    /// Where "Needs you" lives.
    enum NeedsYou: Hashable {
        /// The session list's first section.
        case section
        /// A tab of its own, beside Sessions and Machines.
        case tab
    }

    /// Where the machines live.
    enum Machines: Hashable {
        /// A filter on the one list of every machine's sessions.
        case filter
        /// A level above: the machines, then one machine's sessions.
        case above
    }

    var needsYou: NeedsYou = .section
    var machines: Machines = .filter
}

/// The state screens open in, for previews and the mockup shots; the app
/// leaves it empty. Each screen takes its part as `@State` initial values,
/// which apply once, when the screen is made.
struct Seed {
    /// A sheet that opens over the screen.
    enum Sheet { case pairMachine, pairDevice, questions }

    var sheet: Sheet?
    /// The session composer's text.
    var draft = ""
    /// The pairing sheet's code, and why it paired nothing.
    var pairCode = ""
    var focusComposer = false
    /// The device whose Revoke is being confirmed.
    var revoking: String?
    var machineFilter: String?
    var pairRefusal: PairRefusal?
    var denyReason = ""
    /// Turns a machine's notifications on, as a tap on its toggle does.
    var turnOnNotifications = false
}
