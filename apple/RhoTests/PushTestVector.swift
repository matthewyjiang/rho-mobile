import CryptoKit
import XCTest

/// rho's HPKE test vector (rho docs/push.md) and helpers for sealing other
/// plaintexts to its key.
enum PushTestVector {
    static let privateKeyText = "gFeZHu-PHxrxj0qUkdFqHOMz9pXU24442nWXXER44Ps"
    static let enc = "GvoI097AR6ZDiFFj8RgEdvp921TGqAKeoz-VeWvyrEo"
    static let ct = "PqB1s_g5sVMKu7wj7HfXeLKKxpNqyfka1VljHmLY5lgmnXg8z5FcPI_MIveWKPORQlhnV7Q7frB31YFX3TCJIcdXqiHIHAEYzhfYr1VhbmcPogel3JsCJQSFORZhXYo-wOtc0CeNtgprbx1l6dX-1j06DWrMnxNr-bUo3pGEWQHEeas71uUZGWv8sbWEHfuZvw_YSpiLRz3_rnIBr8yrn36HSaR28vYBRCDcuEGEFMmEQ_D1iHRqCp4"

    static var payload: [AnyHashable: Any] {
        self.payload(enc: enc, ct: ct)
    }

    static func payload(enc: String, ct: String) -> [AnyHashable: Any] {
        ["rho": ["enc": enc, "ct": ct]]
    }

    static func privateKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        let data = try XCTUnwrap(PushContentOpening.base64urlDecode(privateKeyText))
        return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
    }

    /// Seals `plaintext` to the vector's key, so only its version or shape,
    /// not the opening itself, puts it in the fallback under test.
    static func seal(_ plaintext: String, to key: Curve25519.KeyAgreement.PrivateKey) throws -> [AnyHashable: Any] {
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
