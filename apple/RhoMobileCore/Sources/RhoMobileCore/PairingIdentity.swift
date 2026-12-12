import Foundation

/// One non-secret bridge client ID per installation, independent of paired machines.
@MainActor
public enum PairingIdentity {
    public static func clientId(in defaults: UserDefaults = .standard) -> String {
        let key = "rho.pairing.clientId"
        if let saved = defaults.string(forKey: key), UUID(uuidString: saved) != nil {
            return saved
        }
        let id = UUID().uuidString
        defaults.set(id, forKey: key)
        return id
    }
}
