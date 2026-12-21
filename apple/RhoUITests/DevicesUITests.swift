import RhoMobileCore
import XCTest

/// A machine's devices as the user manages them from the phone, in the
/// ordinary app, against a fake machine (`Harness.swift`) whose bridge was
/// set up for its daemon, so the daemon pairs, lists and revokes the
/// devices whose tokens the bridge takes.
@MainActor
final class DevicesUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    /// The phone mints a pairing string; another device (this runner,
    /// through the core's `pair`) redeems it, and is listed once the sheet
    /// closes; Revoke, confirmed, unpairs it.
    func testPairsAnotherDeviceAndRevokesIt() async throws {
        let fake = FakeMachine.start()
        defer { withExtendedLifetime(fake) {} }
        let app = launch(forgetting: true)
        pair(app, fake.pairingCode(name: "devbox"))
        openDevices(app)
        XCTAssertTrue(app.staticTexts["This device"].waitForExistence(timeout: wait), "this device is marked")

        app.buttons["Pair a device"].tap()
        let string = app.staticTexts["Pairing string"]
        XCTAssertTrue(string.waitForExistence(timeout: wait), "a pairing string: \(app.debugDescription)")
        XCTAssertTrue(app.images["QR code"].exists, "and its QR code")
        // XCTest can return from tap after the temporary “Copied” label is gone.
        let before = UIPasteboard.general.changeCount
        app.buttons["Copy"].tap()
        eventually("Copy wrote to the pasteboard") { UIPasteboard.general.changeCount != before }
        XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: wait))
        let pairing = string.label
        XCTAssertTrue(pairing.hasPrefix("rho_pair_2_"), "a one-time code's string")
        let ipad = try await RhoMobileCore.pair(paste: pairing, deviceName: "Test iPad", clientId: "test-ipad")
        XCTAssertEqual(fake.paired().map(\.name).dropFirst(), ["Test iPad"], "the phone, then the other device")
        XCTAssertTrue(ipad.token.hasPrefix("rho_daemon_"), "the other device has a token of its own")
        app.buttons["Done"].tap()

        let row = app.staticTexts["Test-iPad"]
        XCTAssertTrue(row.waitForExistence(timeout: wait), "the new device is listed: \(app.debugDescription)")
        app.buttons["Revoke Test-iPad"].tap()
        let confirm = app.sheets["Revoke Test-iPad?"].buttons["Revoke"]
        XCTAssertTrue(confirm.waitForExistence(timeout: wait), "Revoke asks first")
        confirm.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: wait), "the device is gone: \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["This device"].exists, "this one stays")
    }

    /// Revoking this device, confirmed, removes the machine here too.
    func testRevokingThisDeviceRemovesTheMachine() {
        withFakeMachine { fake in
            let app = launch(forgetting: true)
            pair(app, fake.pairingCode(name: "devbox"))
            openDevices(app)
            let revoke = app.buttons["Revoke this device"]
            XCTAssertTrue(revoke.waitForExistence(timeout: wait), "this device is listed: \(app.debugDescription)")
            revoke.tap()
            let confirm = app.sheets["Revoke this device?"].buttons["Revoke and Remove devbox"]
            XCTAssertTrue(confirm.waitForExistence(timeout: wait), "Revoke asks first, saying the machine goes")
            confirm.tap()
            XCTAssertTrue(app.staticTexts["No machines"].waitForExistence(timeout: wait), "the machine is gone")

            relaunch(app)
            XCTAssertTrue(app.staticTexts["No machines"].waitForExistence(timeout: wait), "and stays gone")
        }
    }

    /// Opens devbox's devices, from the session list, once it is connected.
    private func openDevices(_ app: XCUIApplication) {
        openMachine(app, "devbox")
        expectConnected(app)
        app.buttons["Devices"].tap()
        XCTAssertTrue(app.navigationBars["Devices"].waitForExistence(timeout: wait), "the devices")
    }
}
