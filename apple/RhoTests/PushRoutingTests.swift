import CryptoKit
import XCTest

/// Tap routing uses the sealed payload again, never plaintext machine or
/// session fields the service extension might have written or failed to
/// write. A machine must still be paired now.
final class PushRoutingTests: XCTestCase {
    func testSealedContentRoutesOnlyToACurrentMachine() throws {
        let key = try PushTestVector.privateKey()
        let keys = [(machine: "devbox", key: key)]
        XCTAssertEqual(
            PushRouting.route(enc: PushTestVector.enc, ct: PushTestVector.ct, machineKeys: keys, currentMachines: ["devbox"]),
            .session(machine: "devbox", id: "sess-1")
        )
        XCTAssertEqual(
            PushRouting.route(enc: PushTestVector.enc, ct: PushTestVector.ct, machineKeys: keys, currentMachines: ["workstation"]),
            .machines,
            "a notification that outlived the pairing falls back"
        )
        XCTAssertEqual(
            PushRouting.route(enc: PushTestVector.enc, ct: PushTestVector.ct, machineKeys: [], currentMachines: ["devbox"]),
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
            PushRouting.route(enc: nil, ct: nil, machineKeys: [("devbox", key)], currentMachines: ["devbox"]),
            .machines
        )
        XCTAssertEqual(
            PushRouting.route(enc: PushTestVector.enc, ct: PushTestVector.ct, machineKeys: [("devbox", key)], currentMachines: ["devbox", "workstation"]),
            .session(machine: "devbox", id: "sess-1"),
            "the authenticated payload alone routes"
        )
    }
}
