import RhoMobileCore
import XCTest

/// Pairing as the user pairs, in the ordinary app: this runner starts
/// rho-ui-core's fake daemon behind its fake bridge on 127.0.0.1
/// (`FakeMachine`, only in a `--test-support` build of the XCFramework),
/// hands the app its pairing string, and the app reaches it over a real
/// socket, as it reaches a machine on the tailnet. The camera can't run in
/// the Simulator: a scanned code goes to the same `pair` a typed one does.
@MainActor
final class PairingUITests: XCTestCase {
    /// How long the app gets to pair and connect.
    private let wait: TimeInterval = 20

    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    /// A one-time code pairs this device, and the machine connects; after a
    /// relaunch it connects again with the token from the Keychain; Remove
    /// forgets it, for good.
    func testACodePairsReconnectsAfterARelaunchAndRemoves() {
        withFakeMachine { fake in
            let app = launch(forgetting: true)
            pair(app, fake.pairingCode(name: "devbox"))
            openMachine(app, "devbox")
            expectConnected(app)
            XCTAssertEqual(fake.paired().map(\.platform), ["ios"], "the bridge paired this device")

            app.terminate()
            relaunch(app)
            openMachine(app, "devbox")
            expectConnected(app)

            app.buttons["Remove"].firstMatch.tap()
            let confirm = app.sheets["Remove devbox?"].buttons["Remove"]
            XCTAssertTrue(confirm.waitForExistence(timeout: wait), "Remove asks first")
            confirm.tap()
            XCTAssertTrue(app.staticTexts["No machines"].waitForExistence(timeout: wait), "the machine is gone")

            app.terminate()
            relaunch(app)
            XCTAssertTrue(app.staticTexts["No machines"].waitForExistence(timeout: wait), "and stays gone")
        }
    }

    /// A version-1 string, as `rho daemon bridge pair` prints it, pasted
    /// with the paste button, pairs with the token it carries.
    func testAPastedVersion1StringPairs() {
        withFakeMachine { fake in
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            openMachine(app, "devbox")
            expectConnected(app)
            XCTAssertTrue(fake.paired().isEmpty, "nothing redeemed")
        }
    }

    /// An expired code says so, and the sheet stays up.
    func testAnExpiredCodeSaysSo() {
        withFakeMachine { fake in
            let code = fake.pairingCode(name: "devbox")
            fake.expireCodes()
            let app = launch(forgetting: true)
            pair(app, code)
            XCTAssertTrue(
                app.staticTexts["This code expired. Make a new one."].waitForExistence(timeout: wait),
                "the refusal shows"
            )
            XCTAssertTrue(app.navigationBars["Pair a machine"].exists, "the sheet stays up")
        }
    }

    /// Runs `body` with a fake machine, which lasts until `body` ends: the
    /// app may reach it after the test's last use of it.
    private func withFakeMachine(_ body: (FakeMachine) -> Void) {
        let fake = FakeMachine.start()
        withExtendedLifetime(fake) { body(fake) }
    }

    private func launch(forgetting: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = forgetting ? ["-forget-machines", "YES"] : []
        app.launch()
        return app
    }

    private func relaunch(_ app: XCUIApplication) {
        app.launchArguments = []
        app.launch()
    }

    /// Opens Pair from the empty session list, pastes `pairing` into it
    /// with the paste button, as a user would, and pairs once the paste
    /// landed.
    private func pair(_ app: XCUIApplication, _ pairing: String) {
        let open = app.buttons["Pair a machine"]
        XCTAssertTrue(open.waitForExistence(timeout: wait), "nothing is paired")
        open.tap()
        let field = app.textFields["Pairing code"]
        XCTAssertTrue(field.waitForExistence(timeout: wait), "the pairing sheet")
        UIPasteboard.general.string = pairing
        app.buttons["Paste"].tap()
        let pair = app.buttons["Pair"]
        XCTAssertTrue(pair.wait(for: \.isEnabled, toEqual: true, timeout: wait), "the pasted string")
        pair.tap()
    }

    /// Opens machine `label`, from the session list, once the pairing
    /// sheet is gone: a tap while it slides away lands on nothing.
    private func openMachine(_ app: XCUIApplication, _ label: String) {
        let sheet = app.navigationBars["Pair a machine"]
        XCTAssertTrue(sheet.waitForNonExistence(timeout: wait), "the pairing sheet closed")
        let machines = app.buttons["Machines"]
        XCTAssertTrue(machines.waitForExistence(timeout: wait), "the session list")
        machines.tap()
        let row = app.staticTexts[label]
        XCTAssertTrue(row.waitForExistence(timeout: wait), "\(label) is listed: \(app.debugDescription)")
        row.tap()
    }

    /// The open machine's status says Connected.
    private func expectConnected(_ app: XCUIApplication) {
        let connected = app.staticTexts["Status, Connected"]
        XCTAssertTrue(connected.waitForExistence(timeout: wait), "connected: \(app.debugDescription)")
    }
}
