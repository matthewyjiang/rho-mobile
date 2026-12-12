import XCTest

/// The machine keys the extension lists: one is made once, read back by
/// account, and forgotten. This covers the Keychain query shape itself,
/// which the payload opener's pure tests can't reach.
final class PushKeychainTests: XCTestCase {
    func testAPushKeyIsMadeOnceListedAndDeleted() throws {
        let machine = "test-\(UUID().uuidString)"
        defer { try? PushKeychain.delete(machine) }

        do {
            let first = try PushKeychain.privateKey(for: machine)
            let second = try PushKeychain.privateKey(for: machine)
            XCTAssertEqual(first.rawRepresentation, second.rawRepresentation)
            XCTAssertTrue(PushKeychain.allKeys().contains { $0.machine == machine })

            try PushKeychain.delete(machine)
            XCTAssertFalse(PushKeychain.allKeys().contains { $0.machine == machine })
        } catch let failure as PushKeychainFailure where failure.status == errSecMissingEntitlement {
            // The no-host unit-test runner has no application identifier, so
            // the Simulator refuses its whole Keychain. Signed app builds
            // still exercise this path; CI can't.
            throw XCTSkip("the no-host unit-test runner can't use the Keychain")
        }
    }
}

/// The Keychain service is scoped to each containing app bundle identity,
/// with the notification service extension sharing its app's service, so a
/// prefix-overridden install or debug reset can't erase another install's
/// keys.
final class PushKeychainServiceTests: XCTestCase {
    func testExtensionSharesItsContainingAppsService() {
        XCTAssertEqual(
            PushKeychain.service(bundleID: "com.matthewyjiang.rho"),
            "com.matthewyjiang.rho.push"
        )
        XCTAssertEqual(
            PushKeychain.service(bundleID: "com.matthewyjiang.rho.notifications"),
            "com.matthewyjiang.rho.push"
        )
        XCTAssertEqual(
            PushKeychain.service(bundleID: "com.example.rho"),
            "com.example.rho.push"
        )
        XCTAssertEqual(
            PushKeychain.service(bundleID: "com.example.rho.notifications"),
            "com.example.rho.push"
        )
    }
}
