import XCTest

/// The machine keys the extension lists: one is made once, read back by
/// account, and forgotten. This covers the Keychain query shape itself,
/// which the payload opener's pure tests can't reach.
final class PushKeychainTests: XCTestCase {
    func testInterruptedRotationRecoversOnlyTheCommittedSlot() throws {
        let rotation = PushKeychain.Rotation(alternate: true, before: Data("before".utf8), after: Data("after".utf8))
        let saved = try JSONEncoder().encode(rotation)
        let recovered = try JSONDecoder().decode(PushKeychain.Rotation.self, from: saved)
        XCTAssertEqual(recovered.committedKey(alternate: true), rotation.before)
        XCTAssertEqual(recovered.committedKey(alternate: false), rotation.after)
    }

    func testReplacingTheCredentialRotatesOnlyItsKeyAndRollsBackAFailedSave() throws {
        let machine = "test-\(UUID().uuidString)"
        let other = "test-\(UUID().uuidString)"
        defer {
            try? PushKeychain.delete(machine)
            try? PushKeychain.delete(other)
        }
        do {
            let first = try PushKeychain.publicKey(for: machine)
            let unrelated = try PushKeychain.publicKey(for: other)
            XCTAssertThrowsError(try PushKeychain.rotate(for: machine, alternate: false) { throw CocoaError(.fileWriteUnknown) })
            XCTAssertEqual(try PushKeychain.publicKey(for: machine), first)
            try PushKeychain.rotate(for: machine, alternate: false) {}
            XCTAssertNotEqual(try PushKeychain.publicKey(for: machine), first)
            XCTAssertEqual(try PushKeychain.publicKey(for: other), unrelated)
            XCTAssertEqual(PushKeychain.allKeys().filter { $0.machine == machine }.count, 1)
        } catch let failure as PushKeychainFailure where failure.status == errSecMissingEntitlement {
            throw XCTSkip("the no-host unit-test runner can't use the Keychain")
        }
    }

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
