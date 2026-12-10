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

    /// The composer shows exactly one action by state, concentric with its
    /// rounded end as Messages draws Send, at the default text size and at
    /// AX5: Send before a turn; Stop while one runs with an empty field;
    /// Steer once a steer is typed, back to Stop when it is cleared; Stop
    /// again after the steer goes, and Send once Stop ends the turn.
    func testTheComposerSwitchesOneConcentricAction() {
        executionTimeAllowance = 180 * Double(Self.textSizes.count)
        // The one-line field's height at the size before: each larger size
        // makes it taller, so the size took.
        var smaller: CGFloat = 0
        for size in Self.textSizes {
            withFakeMachine { fake in
                let app = follow(fake, textSize: size)
                let bar = composerBar(app)
                let field = app.descendants(matching: .any).matching(identifier: "Composer").firstMatch
                let opening = "flaky"
                compose(app, opening)
                var sendButton = onlyAction("Send", in: bar, "\(size)")
                XCTAssertTrue(sendButton.wait(for: \.isEnabled, toEqual: true, timeout: wait), "connected, it sends")

                let line = bar.frame
                XCTAssertGreaterThan(line.height, smaller, "\(size): the text size took")
                smaller = line.height
                let inset = assertConcentric(sendButton, in: bar, "\(size): Send")
                keep(app, "composer-one-line-\(size.rawValue)")

                let continuation = "\nwith\nlines"
                typeText(continuation, into: field)
                eventually("\(size): three lines") { bar.frame.height > line.height + 1 }
                let lines = bar.frame
                XCTAssertEqual(lines.maxX - sendButton.frame.midX, inset, accuracy: 1, "\(size): three lines, the trailing inset")
                XCTAssertEqual(lines.maxY - sendButton.frame.midY, inset, accuracy: 1, "\(size): three lines, at the foot")
                keep(app, "composer-three-lines-\(size.rawValue)")

                // Sent, "flaky" leaves its turn running behind a provider
                // retry, long enough to steer and stop it here.
                erase(continuation.count, from: field, in: app)
                sendButton = onlyAction("Send", in: bar, "\(size)")
                XCTAssertTrue(sendButton.wait(for: \.isEnabled, toEqual: true, timeout: wait), "connected, it sends")
                sendButton.tap()
                var stop = onlyAction("Stop", in: bar, "\(size)")
                assertConcentric(stop, in: bar, "\(size): Stop")
                keep(app, "composer-stop-\(size.rawValue)")

                let steering = "wait"
                compose(app, steering)
                var steer = onlyAction("Steer", in: bar, "\(size)")
                assertConcentric(steer, in: bar, "\(size): Steer")
                keep(app, "composer-steer-\(size.rawValue)")

                erase(steering.count, from: field, in: app)
                stop = onlyAction("Stop", in: bar, "\(size)")
                assertConcentric(stop, in: bar, "\(size): cleared, Stop")

                compose(app, steering)
                steer = onlyAction("Steer", in: bar, "\(size)")
                XCTAssertTrue(steer.isEnabled, "the steer can go")
                steer.tap()
                eventually("the steer reached the daemon") { fake.steerTexts(session: "s1") == [steering] }
                stop = onlyAction("Stop", in: bar, "\(size)")
                stop.tap()
                sendButton = onlyAction("Send", in: bar, "\(size)")
                XCTAssertFalse(sendButton.isEnabled, "the stopped turn left the field empty")
            }
        }
    }

    /// The default text size and AX5: the end's size follows the glyph's
    /// linearly, so the two ends of the range stand for those between.
    private static let textSizes: [UIContentSizeCategory] = [.large, .accessibilityExtraExtraExtraLarge]

    /// The composer's glass: the field and its buttons.
    private func composerBar(_ app: XCUIApplication) -> XCUIElement {
        let bar = app.descendants(matching: .any).matching(identifier: "Composer bar").firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: wait), "the composer")
        return bar
    }

    /// The composer's one Send, Stop or Steer, and no other action.
    private func onlyAction(_ name: String, in bar: XCUIElement, _ what: String) -> XCUIElement {
        let action = bar.buttons[name]
        XCTAssertTrue(action.waitForExistence(timeout: wait), "\(what): \(name): \(action)")
        let actions = bar.buttons.matching(NSPredicate(format: "label == 'Send' OR label == 'Steer' OR label == 'Stop'"))
        XCTAssertEqual(actions.count, 1, "\(what): one action in the composer")
        return action
    }

    /// Deletes `count` characters from the focused field, as the delete key
    /// does.
    private func erase(_ count: Int, from field: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(field.wait(for: \.hasKeyboardFocus, toEqual: true, timeout: wait), "the keyboard is in the composer")
        let delete = app.keyboards.keys["delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: wait), "the keyboard's delete key")
        for _ in 0 ..< count {
            delete.tap()
        }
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
