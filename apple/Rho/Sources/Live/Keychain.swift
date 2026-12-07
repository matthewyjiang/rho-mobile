import Foundation
import RhoMobileCore
import Security

/// The bridge tokens, one per machine, in the iOS Keychain: generic
/// passwords under one service, each by its machine's ID, readable once
/// the phone has been unlocked after a restart, and never leaving it: no
/// iCloud sync, no move to a new phone, whose pairing is its own. Nothing
/// else keeps a token.
enum TokenKeychain {
    /// The service every token is kept under.
    static let service = "\(Bundle.main.bundleIdentifier ?? "com.matthewyjiang.rho").bridge"

    /// Keeps `token` as `machine`'s, in place of any it had.
    static func save(_ token: String, for machine: String) throws(KeychainFailure) {
        let data = Data(token.utf8)
        let update: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query(machine) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            let add = query(machine).merging(update) { _, new in new }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainFailure(status: status) }
    }

    /// `machine`'s token, or nil when none is kept.
    static func token(for machine: String) throws(KeychainFailure) -> String? {
        var read = query(machine)
        read[kSecReturnData] = true
        read[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { throw KeychainFailure(status: errSecDecode) }
            return String(decoding: data, as: UTF8.self)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainFailure(status: status)
        }
    }

    /// Forgets `machine`'s token.
    static func delete(_ machine: String) throws(KeychainFailure) {
        try delete(matching: query(machine))
    }

    /// Forgets every machine's token.
    static func deleteAll() throws(KeychainFailure) {
        try delete(matching: [kSecClass: kSecClassGenericPassword, kSecAttrService: service])
    }

    private static func delete(matching query: [CFString: Any]) throws(KeychainFailure) {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainFailure(status: status)
        }
    }

    private static func query(_ machine: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: machine]
    }
}

/// Why the Keychain refused: its status, which carries no secret.
struct KeychainFailure: LocalizedError, CustomStringConvertible {
    let status: OSStatus

    var description: String {
        SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
    }

    var errorDescription: String? { description }

    /// As rho-ui-core says why a keychain couldn't be used, which the
    /// machine's state shows.
    var keychainError: KeychainError {
        status == errSecInteractionNotAllowed ? .locked : .failed(description)
    }
}
