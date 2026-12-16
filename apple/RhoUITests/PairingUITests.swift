import RhoMobileCore
import XCTest

/// Pairing as the user pairs, in the ordinary app, with a fake machine's
/// pairing string (`Harness.swift`). The camera can't run in the
/// Simulator: a scanned code goes to the same `pair` a typed one does.
@MainActor
final class PairingUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    func testSettingsAppearancePersistsButMockupsFollowSystem() {
        let app = launch(forgetting: true)
        openSettings(app)
        expectSelection(app, "System")
        app.buttons["Light"].tap()
        expectSelection(app, "Light")
        keep(app, "settings-light")
        app.buttons["Dark"].tap()
        expectSelection(app, "Dark")
        keep(app, "settings-dark")

        let fixture = launch(forgetting: false, mockup: "13-settings-offline")
        expectSelection(fixture, "System")
        XCTAssertEqual(fixture.buttons["Machines"].value as? String, "0 of 2 connected")

        relaunch(app)
        XCTAssertTrue(app.buttons["Pair a machine"].wait(for: \.isHittable, toEqual: true, timeout: wait))
        keep(app, "sessions-dark-relaunched")
        openSettings(app)
        expectSelection(app, "Dark")
        keep(app, "settings-dark-relaunched")
        app.buttons["System"].tap()
        expectSelection(app, "System")
        keep(app, "settings-system-reset")
        relaunch(app)
        openSettings(app)
        expectSelection(app, "System")
    }

    func testSettingsMachinesAndPairReturnThroughOneStack() {
        withFakeMachine { fake in
            let app = launch(forgetting: true)
            openSettings(app)
            let machines = app.buttons["Machines"]
            XCTAssertEqual(machines.value as? String, "None paired")
            machines.tap()
            let pairFirst = app.buttons["Pair a machine"]
            XCTAssertTrue(pairFirst.wait(for: \.isHittable, toEqual: true, timeout: wait))
            pairFirst.tap()
            let cancel = app.navigationBars["Pair a machine"].buttons["Cancel"]
            XCTAssertTrue(cancel.waitForExistence(timeout: wait))
            cancel.tap()
            pairingClosed(app)
            app.navigationBars["Machines"].buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: wait))
            app.navigationBars["Settings"].buttons.element(boundBy: 0).tap()
            let bar = app.navigationBars.firstMatch
            XCTAssertTrue(bar.buttons["Settings"].wait(for: \.isHittable, toEqual: true, timeout: wait))
            XCTAssertTrue(bar.buttons["Machines"].isHittable)
            pair(app, fake.pairingCode(name: "devbox"))
            pairingClosed(app)
            openSettings(app)
            eventually("Settings reflects the connected machine") { machines.value as? String == "1 of 1 connected" }
            machines.tap()
            XCTAssertTrue(app.staticTexts["devbox"].waitForExistence(timeout: wait))
        }
    }

    private func openSettings(_ app: XCUIApplication) {
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: wait))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: wait))
    }

    private func expectSelection(_ app: XCUIApplication, _ choice: String) {
        XCTAssertTrue(app.buttons[choice].wait(for: \.isSelected, toEqual: true, timeout: wait))
        for other in ["System", "Light", "Dark"] where other != choice {
            XCTAssertFalse(app.buttons[other].isSelected)
        }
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

            relaunch(app)
            openMachine(app, "devbox")
            expectConnected(app)

            app.buttons["Remove"].firstMatch.tap()
            let confirm = app.sheets["Remove devbox?"].buttons["Remove"]
            XCTAssertTrue(confirm.waitForExistence(timeout: wait), "Remove asks first")
            confirm.tap()
            XCTAssertTrue(app.staticTexts["No machines"].waitForExistence(timeout: wait), "the machine is gone")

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
}
