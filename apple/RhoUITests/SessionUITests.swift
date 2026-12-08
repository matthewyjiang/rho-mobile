import RhoMobileCore
import XCTest

/// A session as the user follows it, in the ordinary app, paired with a
/// fake machine (`Harness.swift`): the list, the session's transcript as it
/// streams, the composer, and coming back from the background.
@MainActor
final class SessionUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    /// From the list to a session, a prompt sent from the composer starts
    /// one turn, whose reply streams in; once the turn ends, its tool call
    /// folds behind "Worked for", and opens from there.
    func testAPromptStreamsItsReplyWithItsToolCallFolded() {
        withFakeMachine { fake in
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            openSession(app, titled: "first")
            eventually("the session is followed") { fake.followers(session: "s1") == 1 }

            // The fake daemon moves a file with `apply_patch`, then answers.
            send(app, "move")
            XCTAssertTrue(app.staticTexts["Moved."].waitForExistence(timeout: wait), "the reply: \(app.debugDescription)")
            XCTAssertEqual(fake.prompts(session: "s1"), 1, "one turn")

            let worked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Worked for'")).firstMatch
            XCTAssertTrue(worked.waitForExistence(timeout: wait), "the turn's header: \(app.debugDescription)")
            XCTAssertEqual(worked.value as? String, "Folded")
            let call = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'apply_patch'")).firstMatch
            XCTAssertFalse(call.exists, "the call folds behind the header")
            worked.tap()
            XCTAssertTrue(call.waitForExistence(timeout: wait), "opened, the call shows: \(app.debugDescription)")
        }
    }

    /// In the background the app closes its connection; meanwhile the
    /// session goes on. Back in the foreground the app dials again, and the
    /// session catches up from where it left off (a tail, not a replay).
    func testComingBackFromTheBackgroundCatchesUp() {
        withFakeMachine { fake in
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            openSession(app, titled: "first")
            eventually("the session is followed") { fake.followers(session: "s1") == 1 }
            // A turn seen live leaves the app a place in the session's
            // stream to go on from; a replay alone leaves none.
            send(app, "move")
            XCTAssertTrue(app.staticTexts["Moved."].waitForExistence(timeout: wait), "the reply: \(app.debugDescription)")
            let tails = fake.tails(session: "s1")

            XCUIDevice.shared.press(.home)
            eventually("the app closed its connection") { fake.followers(session: "s1") == 0 }
            fake.deliver(session: "s1", reply: "Done while you were away.")

            app.activate()
            XCTAssertTrue(
                app.staticTexts["Done while you were away."].waitForExistence(timeout: wait),
                "the session caught up: \(app.debugDescription)"
            )
            XCTAssertGreaterThan(fake.tails(session: "s1"), tails, "from its cursor, not a replay")
            XCTAssertEqual(fake.followers(session: "s1"), 1, "followed again")
        }
    }

    /// Opens the session titled `title` from the session list.
    private func openSession(_ app: XCUIApplication, titled title: String) {
        pairingClosed(app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: wait), "\(title) is listed: \(app.debugDescription)")
        row.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: wait), "the session opened")
    }

    /// Types `text` in the composer and sends it.
    private func send(_ app: XCUIApplication, _ text: String) {
        let composer = app.descendants(matching: .any).matching(identifier: "Composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: wait), "the composer")
        composer.tap()
        composer.typeText(text)
        let send = app.buttons["Send"]
        XCTAssertTrue(send.isEnabled, "connected, it sends")
        send.tap()
    }
}
