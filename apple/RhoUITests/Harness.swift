import RhoMobileCore
import XCTest

/// What the UI tests share: the ordinary app, launched as the user opens
/// it, and rho-ui-core's fake daemon behind its fake bridge, which this
/// runner starts on 127.0.0.1 (`FakeMachine`, only in a `--test-support`
/// build of the XCFramework), so the app reaches it over a real socket, as
/// it reaches a machine on the tailnet.
@MainActor
extension XCTestCase {
    /// How long the app gets to pair, connect, or show what a test waits
    /// for.
    var wait: TimeInterval { 20 }

    /// Runs `body` with a fake machine, which lasts until `body` ends: the
    /// app may reach it after the test's last use of it.
    func withFakeMachine(_ body: (FakeMachine) -> Void) {
        let fake = FakeMachine.start()
        withExtendedLifetime(fake) { body(fake) }
    }

    func launch(forgetting: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = forgetting ? ["-forget-machines", "YES"] : []
        app.launch()
        return app
    }

    func relaunch(_ app: XCUIApplication) {
        app.launchArguments = []
        app.launch()
    }

    /// Opens Pair from the empty session list, types or pastes `pairing`
    /// into it, and pairs.
    func pair(_ app: XCUIApplication, _ pairing: String, pasting: Bool = false) {
        let open = app.buttons["Pair a machine"]
        XCTAssertTrue(open.waitForExistence(timeout: wait), "nothing is paired")
        open.tap()
        let field = app.textFields["Pairing code"]
        XCTAssertTrue(field.waitForExistence(timeout: wait), "the pairing sheet")
        if pasting {
            UIPasteboard.general.string = pairing
            app.buttons["Paste"].tap()
        } else {
            field.tap()
            field.typeText(pairing)
        }
        app.buttons["Pair"].tap()
    }

    /// Opens machine `label`, from the session list.
    func openMachine(_ app: XCUIApplication, _ label: String) {
        let machines = app.buttons["Machines"]
        XCTAssertTrue(machines.waitForExistence(timeout: wait), "the session list")
        machines.tap()
        let row = app.staticTexts[label]
        XCTAssertTrue(row.waitForExistence(timeout: wait), "\(label) is listed: \(app.debugDescription)")
        row.tap()
    }

    /// The open machine's status says Connected.
    func expectConnected(_ app: XCUIApplication) {
        let connected = app.staticTexts["Status, Connected"]
        XCTAssertTrue(connected.waitForExistence(timeout: wait), "connected: \(app.debugDescription)")
    }

    /// Waits for `condition`, which the fake machine answers, to hold.
    func eventually(_ what: String, _ condition: () -> Bool) {
        let deadline = Date.now.addingTimeInterval(wait)
        while !condition() {
            guard Date.now < deadline else { return XCTFail("timed out waiting: \(what)") }
            RunLoop.current.run(until: .now.addingTimeInterval(0.1))
        }
    }

    /// Launches the app, pairs it with `fake`, and opens session "first"
    /// (`s1`) once it is followed.
    func follow(_ fake: FakeMachine) -> XCUIApplication {
        let app = launch(forgetting: true)
        pair(app, fake.pairing(name: "devbox"), pasting: true)
        openSession(app, titled: "first")
        eventually("the session is followed") { fake.followers(session: "s1") == 1 }
        return app
    }

    /// Opens the session titled `title` from the session list.
    func openSession(_ app: XCUIApplication, titled title: String) {
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: wait), "\(title) is listed: \(app.debugDescription)")
        row.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: wait), "the session opened")
    }

    /// Types `text` in the composer and sends it.
    func send(_ app: XCUIApplication, _ text: String) {
        let composer = app.descendants(matching: .any).matching(identifier: "Composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: wait), "the composer")
        composer.tap()
        composer.typeText(text)
        let send = app.buttons["Send"]
        XCTAssertTrue(send.isEnabled, "connected, it sends")
        send.tap()
    }
}
