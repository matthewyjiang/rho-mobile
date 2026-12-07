import Foundation
import RhoMobileCore

// What the screens show that rho-mobile-core's API doesn't carry yet.
// `PairedDevice`, `PairingCode` and `PairRefusal` mirror the rho-protocol
// types the core will expose, so M4 replaces them with the generated ones
// rather than reshaping a screen.

/// A paired machine as the app lists it: the app's own model, joining what
/// it keeps of a machine with its connection's events. The core's
/// `Machine` holds the token and no label.
struct MachineSummary: Identifiable, Hashable {
    /// The core's `Machine.id`, which `SessionRow.machine` names.
    let id: String
    /// What the pairing string named it.
    var label: String
    /// The bridge's address.
    var address: String
    /// From `ClientEvent.connection`.
    var state: ConnectionState
    /// Whether its hello names the `push` feature, so it can notify.
    var canPush: Bool
    /// Whether this device registered for its notifications.
    var pushOn: Bool = false
}

/// A device paired with a machine's bridge, as rho-protocol's `Device` and
/// `DeviceListResponse.this_device` give it.
struct PairedDevice: Identifiable, Hashable {
    var id: String { name }
    let name: String
    /// Such as `ios` or `macos`.
    let platform: String?
    /// Unix seconds.
    let lastSeen: Int64?
    let connected: Bool
    /// Whether it is the device the app runs on.
    let isThisDevice: Bool
}

/// A pairing code a paired client minted, as rho-protocol's
/// `DevicePairResponse` gives it.
struct PairingCode: Hashable {
    /// `rho_pair_2_…`, which the QR code holds too.
    let pairing: String
    /// Unix seconds.
    let expiresAt: Int64
}

/// Why redeeming a pairing string paired nothing: the bridge's answer to
/// `POST /pair` (rho's `CodeRefused`), or a string that isn't one.
enum PairRefusal: Hashable {
    /// Not a pairing string.
    case notPairing
    /// Unknown to the machine, or already used (403).
    case used
    /// Expired before it was presented (410).
    case expired
    /// The bridge couldn't be reached.
    case unreachable(String)

    var line: String {
        switch self {
        case .notPairing: "Not a pairing code."
        case .used: "This code was already used. Make a new one."
        case .expired: "This code expired. Make a new one."
        case let .unreachable(why): "Can't reach the machine: \(why)"
        }
    }
}

extension InputPrompt {
    /// The answer a choices form's text is a reason for, if it goes with
    /// that one alone: rho-ui-core's `TextBox.enter` (an approval's Deny;
    /// none for a plan's feedback, which goes with any answer). The core
    /// doesn't carry it yet, so until M4 adds it to `InputForm.choices`
    /// this reads it from the forms rho-ui-core makes: an approval is the
    /// one with an accepting answer.
    var textEnter: InputOption? {
        guard case let .choices(choices, textHint) = form, textHint != nil,
              choices.contains(where: { $0.kind == .accept })
        else { return nil }
        return choices.first { $0.kind == .reject }
    }
}
