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
            let app = follow(fake)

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

    /// A session whose turn ended while nobody looked shows Done; opening
    /// it is seeing it, so back on the list it shows Done no more.
    func testOpeningASessionClearsItsDone() {
        withFakeMachine { fake in
            fake.saveSession(id: "fresh", title: "Sort tally ties")
            fake.deliver(session: "fresh", reply: "Delivered.")
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            pairingClosed(app)
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sort tally ties'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: wait), "fresh is listed: \(app.debugDescription)")
            eventually("fresh shows Done") { row.label.contains("Done") }
            keep(app, "done-before-opening")

            row.tap()
            let bar = app.navigationBars["Sort tally ties"]
            XCTAssertTrue(bar.waitForExistence(timeout: wait), "the session opened")
            bar.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(row.waitForExistence(timeout: wait), "back on the list")
            eventually("fresh shows Done no more") { !row.label.contains("Done") }
            keep(app, "seen-after-opening")
        }
    }

    /// Send sits concentric with the composer's rounded end, as Messages
    /// draws it: on one line, centred on the field, its circle inset alike
    /// from the top, the bottom and the trailing edge; on three, at the
    /// field's foot, inset as on one. At the default text size, AX2 and
    /// AX5.
    func testSendSitsConcentricWithTheComposersEnd() {
        executionTimeAllowance = 180 * Double(Self.textSizes.count)
        // The one-line field's height at the size before: each larger size
        // makes it taller, so the size took.
        var smaller: CGFloat = 0
        for size in Self.textSizes {
            withFakeMachine { fake in
                let app = follow(fake, textSize: size)
                let bar = composerBar(app)
                compose(app, "move")
                let send = app.buttons["Send"]
                XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: wait), "connected, it sends")

                let line = bar.frame
                XCTAssertGreaterThan(line.height, smaller, "\(size): the text size took")
                smaller = line.height
                let inset = assertConcentric(send, in: bar, "\(size): Send")
                keep(app, "composer-one-line-\(size.rawValue)")

                app.descendants(matching: .any).matching(identifier: "Composer").firstMatch
                    .typeText("\nwith one object per tally\nand say so")
                eventually("\(size): three lines") { bar.frame.height > line.height + 1 }
                let lines = bar.frame
                XCTAssertEqual(lines.maxX - send.frame.midX, inset, accuracy: 1, "\(size): three lines, the trailing inset")
                XCTAssertEqual(lines.maxY - send.frame.midY, inset, accuracy: 1, "\(size): three lines, at the foot")
                keep(app, "composer-three-lines-\(size.rawValue)")
            }
        }
    }

    /// While a turn runs, Stop takes Send's place: alone, concentric with
    /// the end as Send is; with a steer typed, Steer takes the end and Stop
    /// sits beside it, centred alike.
    func testStopSitsConcentricWhileATurnRuns() {
        executionTimeAllowance = 180 * Double(Self.textSizes.count)
        for size in Self.textSizes {
            withFakeMachine { fake in
                let app = follow(fake, textSize: size)
                let bar = composerBar(app)
                // The fake daemon's turn waits for `ls` to be allowed. Once
                // its card shows the keyboard goes, which the sent prompt's
                // draft and "Sending" went before: Stop is alone.
                send(app, "list files")
                XCTAssertTrue(app.buttons["Allow once"].waitForExistence(timeout: wait), "the card: \(app.debugDescription)")
                XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: wait), "the keyboard went")
                let stop = app.buttons["Stop"]
                XCTAssertTrue(stop.exists, "the turn runs: \(app.debugDescription)")
                assertConcentric(stop, in: bar, "\(size): Stop")
                keep(app, "composer-stop-\(size.rawValue)")

                compose(app, "also")
                let steer = app.buttons["Steer"]
                XCTAssertTrue(steer.waitForExistence(timeout: wait), "a steer to send: \(app.debugDescription)")
                assertConcentric(steer, in: bar, "\(size): Steer")
                XCTAssertEqual(stop.frame.midY, steer.frame.midY, accuracy: 1, "\(size): Stop beside Steer")
                XCTAssertLessThan(stop.frame.maxX, steer.frame.midX, "\(size): Stop before Steer")
                keep(app, "composer-steer-\(size.rawValue)")
            }
        }
    }

    /// The default text size, AX2 and AX5.
    private static let textSizes: [UIContentSizeCategory] = [.large, .accessibilityLarge, .accessibilityExtraExtraExtraLarge]

    /// The composer's glass: the field and its buttons.
    private func composerBar(_ app: XCUIApplication) -> XCUIElement {
        let bar = app.descendants(matching: .any).matching(identifier: "Composer bar").firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: wait), "the composer")
        return bar
    }

    /// Asserts `button` sits concentric with the end of a one-line `bar`:
    /// the bar is as tall as its end is round, and the button's centre is
    /// the corner's. Returns that inset, from the bottom and the trailing
    /// edge.
    @discardableResult
    private func assertConcentric(_ button: XCUIElement, in bar: XCUIElement, _ what: String) -> CGFloat {
        let end = bar.frame
        let inset = end.maxX - button.frame.midX
        XCTAssertEqual(inset, end.height / 2, accuracy: 1, "\(what): one line, concentric with the end")
        XCTAssertEqual(button.frame.midY, end.midY, accuracy: 1, "\(what): one line, centred")
        return inset
    }

    /// In the background the app closes its connection; meanwhile the
    /// session goes on. Back in the foreground the app dials again, and the
    /// session catches up from where it left off (a tail, not a replay).
    func testComingBackFromTheBackgroundCatchesUp() {
        withFakeMachine { fake in
            let app = follow(fake)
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
}
