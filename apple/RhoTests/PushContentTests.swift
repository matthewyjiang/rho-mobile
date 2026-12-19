import CryptoKit
import XCTest

/// The push payload opener the app and notification service extension both
/// compile, against rho's own test vector (rho docs/push.md), the choice of
/// which machine's key opened a notification, and every fallback that keeps
/// the clear alert.
final class PushContentTests: XCTestCase {
    /// rho's vector opens to its plaintext exactly, through the same code
    /// the extension runs.
    func testRhoTestVectorOpens() throws {
        let key = try PushTestVector.privateKey()
        XCTAssertEqual(
            PushContentOpening.base64urlEncode(key.publicKey.rawRepresentation),
            "QxDul9iMwfCIpVdsd6sM9cOseX89lROcbIS1QpxZZio"
        )
        let result = PushContentOpening.open(userInfo: PushTestVector.payload, machineKeys: [("devbox", key)])
        XCTAssertEqual(result, .opened(machine: "devbox", content: PushContent(
            session: "sess-1",
            request: 7,
            fingerprint: "EcYTbjOkUQSGXUGCQXDDTg",
            title: "Fix the flaky test",
            question: "Run `cargo test`?",
            choices: ["Allow once", "Deny"]
        )))
    }

    /// A wrong machine's key doesn't open, and the right one later in the
    /// Keychain's list still does: the opened key names the machine.
    func testTheMachineWhoseKeyOpensItWins() throws {
        let wrong = Curve25519.KeyAgreement.PrivateKey()
        let key = try PushTestVector.privateKey()
        let result = PushContentOpening.open(
            userInfo: PushTestVector.payload,
            machineKeys: [("workstation", wrong), ("devbox", key)]
        )
        guard case let .opened(machine, _) = result else {
            return XCTFail("the vector opens: \(result)")
        }
        XCTAssertEqual(machine, "devbox")
    }

    /// None of the fallback cases replaces the clear alert: no `rho`, no
    /// key opening it, a validly sealed unsupported version, and validly
    /// sealed content missing what version 1 needs.
    func testFallbacksKeepTheClearAlert() throws {
        let key = try PushTestVector.privateKey()
        XCTAssertEqual(
            PushContentOpening.open(userInfo: [:], machineKeys: [("devbox", key)]),
            .fallback(.noSealedContent)
        )
        XCTAssertEqual(
            PushContentOpening.open(
                userInfo: PushTestVector.payload,
                machineKeys: [("workstation", Curve25519.KeyAgreement.PrivateKey())]
            ),
            .fallback(.noKeyOpened)
        )

        let versionTwo = try PushTestVector.seal(#"{"v":2,"session":"sess-1"}"#, to: key)
        XCTAssertEqual(
            PushContentOpening.open(userInfo: versionTwo, machineKeys: [("devbox", key)]),
            .fallback(.unsupportedVersion)
        )
        let incomplete = try PushTestVector.seal(#"{"v":1,"session":"sess-1"}"#, to: key)
        XCTAssertEqual(
            PushContentOpening.open(userInfo: incomplete, machineKeys: [("devbox", key)]),
            .fallback(.invalidContent)
        )
    }
}
