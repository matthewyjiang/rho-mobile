import CryptoKit
import XCTest

/// The push payload opener the app and notification service extension both
/// compile, against rho's own test vector (rho docs/push.md), the choice of
/// which machine's key opened a notification, and every fallback that keeps
/// the clear alert.
final class PushContentTests: XCTestCase {
    private let vectorKey = "gFeZHu-PHxrxj0qUkdFqHOMz9pXU24442nWXXER44Ps"
    private let vectorEnc = "GvoI097AR6ZDiFFj8RgEdvp921TGqAKeoz-VeWvyrEo"
    private let vectorCt = "PqB1s_g5sVMKu7wj7HfXeLKKxpNqyfka1VljHmLY5lgmnXg8z5FcPI_MIveWKPORQlhnV7Q7frB31YFX3TCJIcdXqiHIHAEYzhfYr1VhbmcPogel3JsCJQSFORZhXYo-wOtc0CeNtgprbx1l6dX-1j06DWrMnxNr-bUo3pGEWQHEeas71uUZGWv8sbWEHfuZvw_YSpiLRz3_rnIBr8yrn36HSaR28vYBRCDcuEGEFMmEQ_D1iHRqCp4"

    /// rho's vector opens to its plaintext exactly, through the same code
    /// the extension runs.
    func testRhoTestVectorOpens() throws {
        let key = try privateKey(vectorKey)
        XCTAssertEqual(
            PushContentOpening.base64urlEncode(key.publicKey.rawRepresentation),
            "QxDul9iMwfCIpVdsd6sM9cOseX89lROcbIS1QpxZZio"
        )
        let result = PushContentOpening.open(userInfo: payload(enc: vectorEnc, ct: vectorCt), machineKeys: [("devbox", key)])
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
        let key = try privateKey(vectorKey)
        let result = PushContentOpening.open(
            userInfo: payload(enc: vectorEnc, ct: vectorCt),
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
        let key = try privateKey(vectorKey)
        XCTAssertEqual(
            PushContentOpening.open(userInfo: [:], machineKeys: [("devbox", key)]),
            .fallback(.noSealedContent)
        )
        XCTAssertEqual(
            PushContentOpening.open(
                userInfo: payload(enc: vectorEnc, ct: vectorCt),
                machineKeys: [("workstation", Curve25519.KeyAgreement.PrivateKey())]
            ),
            .fallback(.noKeyOpened)
        )

        let versionTwo = try seal(#"{"v":2,"session":"sess-1"}"#, to: key)
        XCTAssertEqual(
            PushContentOpening.open(userInfo: versionTwo, machineKeys: [("devbox", key)]),
            .fallback(.unsupportedVersion)
        )
        let incomplete = try seal(#"{"v":1,"session":"sess-1"}"#, to: key)
        XCTAssertEqual(
            PushContentOpening.open(userInfo: incomplete, machineKeys: [("devbox", key)]),
            .fallback(.invalidContent)
        )
    }

    private func payload(enc: String, ct: String) -> [AnyHashable: Any] {
        ["rho": ["enc": enc, "ct": ct]]
    }

    private func privateKey(_ base64url: String) throws -> Curve25519.KeyAgreement.PrivateKey {
        let data = try XCTUnwrap(PushContentOpening.base64urlDecode(base64url))
        return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
    }

    /// Seals invalid content to the vector's key, so only its version or
    /// shape, not the opening itself, puts it in the fallback under test.
    private func seal(_ plaintext: String, to key: Curve25519.KeyAgreement.PrivateKey) throws -> [AnyHashable: Any] {
        var sender = try HPKE.Sender(
            recipientKey: key.publicKey,
            ciphersuite: .Curve25519_SHA256_ChachaPoly,
            info: Data("rho push v1".utf8)
        )
        let ciphertext = try sender.seal(Data(plaintext.utf8), authenticating: Data())
        return payload(
            enc: PushContentOpening.base64urlEncode(sender.encapsulatedKey),
            ct: PushContentOpening.base64urlEncode(ciphertext)
        )
    }
}
