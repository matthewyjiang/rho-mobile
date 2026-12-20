import CryptoKit
import XCTest

/// Tap routing uses the sealed payload again, never plaintext machine or
/// session fields the service extension might have written or failed to
/// write. A machine must still be paired now.
final class PushRoutingTests: XCTestCase {
    private let tap = PendingPush.sealed(enc: PushTestVector.enc, ct: PushTestVector.ct)

    func testQueuedTapUsesTheKeyAtConsumptionEvenWhenIDsAreReused() throws {
        let old = try PushTestVector.privateKey()
        let fresh = Curve25519.KeyAgreement.PrivateKey()
        let queued = tap
        let session = PushRoute.session(machine: "devbox", id: "sess-1")
        XCTAssertEqual(queued.route(machineKeys: [("devbox", old)], currentMachines: ["devbox"]), session)
        XCTAssertEqual(queued.route(machineKeys: [("devbox", fresh)], currentMachines: ["devbox"]), .machines)
        let payload = try PushTestVector.seal(
            #"{"v":1,"session":"sess-1","request":1,"fingerprint":"test","title":"New","question":"Ready?"}"#,
            to: fresh
        )
        let rho = try XCTUnwrap(payload["rho"] as? [String: String])
        let new = PendingPush.sealed(enc: rho["enc"], ct: rho["ct"])
        XCTAssertEqual(new.route(machineKeys: [("devbox", fresh)], currentMachines: ["devbox"]), session)
    }

    func testSealedContentRoutesOnlyToACurrentMachine() throws {
        let key = try PushTestVector.privateKey()
        let keys = [(machine: "devbox", key: key)]
        XCTAssertEqual(
            tap.route(machineKeys: keys, currentMachines: ["devbox"]),
            .session(machine: "devbox", id: "sess-1")
        )
        XCTAssertEqual(
            tap.route(machineKeys: keys, currentMachines: ["workstation"]),
            .machines,
            "a notification that outlived the pairing falls back"
        )
        XCTAssertEqual(
            tap.route(machineKeys: [], currentMachines: ["devbox"]),
            .machines,
            "its key gone reads as no machine opening it"
        )
    }

    func testTapBoundaryTakesNoPlaintextRoutingFields() throws {
        let key = try PushTestVector.privateKey()
        // The typed tap boundary has no plaintext machine or session input:
        // absent sealed bytes fall back even where a notification carried
        // forged plaintext fields, which the delegate never reads.
        XCTAssertEqual(
            PendingPush.sealed(enc: nil, ct: nil).route(machineKeys: [("devbox", key)], currentMachines: ["devbox"]),
            .machines
        )
        XCTAssertEqual(
            tap.route(machineKeys: [("devbox", key)], currentMachines: ["devbox", "workstation"]),
            .session(machine: "devbox", id: "sess-1"),
            "the authenticated payload alone routes"
        )
    }
}
