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
            PushRouting.route(userInfo: PushTestVector.payload, machineKeys: keys, currentMachines: ["devbox"]),
            .session(machine: "devbox", id: "sess-1")
        )
        XCTAssertEqual(
            PushRouting.route(userInfo: PushTestVector.payload, machineKeys: keys, currentMachines: ["workstation"]),
            .machines,
            "a notification that outlived the pairing falls back"
        )
        XCTAssertEqual(
            PushRouting.route(userInfo: PushTestVector.payload, machineKeys: [], currentMachines: ["devbox"]),
            .machines,
            "its key gone reads as no machine opening it"
        )
    }

    func testPlaintextRoutingFieldsAreIgnored() throws {
        let key = try PushTestVector.privateKey()
        let plaintextOnly: [AnyHashable: Any] = [
            "rho.machine": "devbox",
            "rho.session": "sess-1",
        ]
        XCTAssertEqual(
            PushRouting.route(userInfo: plaintextOnly, machineKeys: [("devbox", key)], currentMachines: ["devbox"]),
            .machines
        )

        var conflicting = PushTestVector.payload
        conflicting["rho.machine"] = "workstation"
        conflicting["rho.session"] = "forged"
        XCTAssertEqual(
            PushRouting.route(userInfo: conflicting, machineKeys: [("devbox", key)], currentMachines: ["devbox", "workstation"]),
            .session(machine: "devbox", id: "sess-1"),
            "the authenticated payload, not the forged plaintext, routes"
        )
    }
}
