import RhoMobileCore
import XCTest

/// Settling, snoozing, restoring and pinning a session from the list, in
/// the ordinary app paired with a fake machine (`Harness.swift`): each
/// through a row's swipe actions or its context menu, as on the desktop
/// through a row's menu. The fake daemon keeps each mark, and the list
/// shows it.
@MainActor
final class MarksUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    /// A fresh session snoozed from its swipe actions goes to the Snoozed
    /// shelf; restored from its context menu, it comes back; pinned from
    /// its leading swipe, it offers Unpin; settled, it leaves the list.
    func testASessionMovesBetweenShelvesFromItsRow() {
        withFakeMachine { fake in
            fake.saveSession(id: "fresh", title: "Sort tally ties")
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            pairingClosed(app)
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sort tally ties")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: wait), "fresh is listed: \(app.debugDescription)")

            row.swipeLeft()
            let snooze = app.buttons["Snooze"]
            XCTAssertTrue(snooze.waitForExistence(timeout: wait), "the trailing swipe actions")
            keep(app, "swipe-trailing")
            snooze.tap()
            let hour = app.buttons["1 hour"]
            XCTAssertTrue(hour.waitForExistence(timeout: wait), "the snoozes")
            keep(app, "snooze-dialog")
            hour.tap()
            let snoozed = app.buttons["shelf-snoozed"]
            XCTAssertTrue(snoozed.waitForExistence(timeout: wait), "the Snoozed shelf: \(app.debugDescription)")
            XCTAssertTrue(row.waitForNonExistence(timeout: wait), "snoozed, it leaves the active list")

            snoozed.tap()
            XCTAssertTrue(row.waitForExistence(timeout: wait), "on the open shelf")
            row.press(forDuration: 1)
            let restore = app.buttons["Restore"]
            XCTAssertTrue(restore.waitForExistence(timeout: wait), "the context menu: \(app.debugDescription)")
            keep(app, "context-menu")
            restore.tap()
            XCTAssertTrue(snoozed.waitForNonExistence(timeout: wait), "restored, the shelf empties")

            row.swipeRight()
            let pin = app.buttons["Pin"]
            XCTAssertTrue(pin.waitForExistence(timeout: wait), "the leading swipe actions")
            keep(app, "swipe-leading")
            pin.tap()
            row.swipeRight()
            let unpin = app.buttons["Unpin"]
            XCTAssertTrue(unpin.waitForExistence(timeout: wait), "pinned, it offers Unpin")
            unpin.tap()
            row.swipeLeft()
            let settle = app.buttons["Settle"]
            XCTAssertTrue(settle.waitForExistence(timeout: wait), "unpinned, it settles")
            settle.tap()
            XCTAssertTrue(row.waitForNonExistence(timeout: wait), "settled, it leaves the active list")
        }
    }

    /// A daemon from before session marks refuses a restore: the app says
    /// why, and the session goes back where its daemon has it, settled.
    func testARefusedMoveSaysWhy() {
        let fake = FakeMachine.startBeforeMarks()
        withExtendedLifetime(fake) {
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            pairingClosed(app)
            let settled = app.buttons["shelf-settled"]
            XCTAssertTrue(settled.waitForExistence(timeout: wait), "the Settled shelf: \(app.debugDescription)")
            settled.tap()
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "first")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: wait), "s1 is listed: \(app.debugDescription)")
            row.swipeRight()
            let restore = app.buttons["Restore"]
            XCTAssertTrue(restore.waitForExistence(timeout: wait), "a settled row offers Restore")
            restore.tap()
            let alert = app.alerts["Couldn't move the session"]
            XCTAssertTrue(alert.waitForExistence(timeout: wait), "the refusal: \(app.debugDescription)")
            keep(app, "refused")
            alert.buttons["OK"].tap()
            eventually("both back on the shelf") { settled.label.hasSuffix("2") }
            // Settled, it offers Restore again; active, it wouldn't.
            row.swipeRight()
            XCTAssertTrue(restore.waitForExistence(timeout: wait), "back on its shelf: \(app.debugDescription)")
        }
    }

    /// Keeps a screenshot of `app` as `name`, for the pull request.
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
