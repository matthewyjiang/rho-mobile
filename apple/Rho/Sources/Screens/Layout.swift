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

/// Initial UI state a screen takes from its environment: what previews and
/// the mockup shots open a screen in. The app itself leaves it empty.
struct Seed {
    /// A sheet that opens over the screen.
    enum Sheet { case pairMachine, pairDevice, questions }

    var sheet: Sheet?
    var draft = ""
    var focusComposer = false
    var revoking: String?
    var machineFilter: String?
    var pairRefusal: PairRefusal?
    var denyReason = ""
    /// Turns a machine's notifications on, as a tap on its toggle does.
    var turnOnNotifications = false
}

extension EnvironmentValues {
    @Entry var seed = Seed()
}
