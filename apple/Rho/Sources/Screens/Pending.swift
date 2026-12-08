import Foundation
import RhoMobileCore

// What the screens show that rho-mobile-core's API doesn't carry yet.
// `PairedDevice` and `PairingCode` mirror the types rho-ui-core's device
// methods give, which the core will expose (B2), so it replaces them with
// the generated ones rather than reshaping a screen.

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
