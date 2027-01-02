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

    /// `/handoff` starts the session over on its model: its row names the
    /// model once, for VoiceOver too, and is no compaction.
    func testAHandoffShowsAsOne() {
        withFakeMachine { fake in
            let app = follow(fake)
            send(app, "move")
            XCTAssertTrue(app.staticTexts["Moved."].waitForExistence(timeout: wait), "the reply: \(app.debugDescription)")
            send(app, "/handoff")
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Handed off to Small, 247k to 54k tokens'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: wait), "the handoff: \(app.debugDescription)")
            let compaction = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Context compacted'")).firstMatch
            XCTAssertFalse(compaction.exists)
        }
    }

    /// A finished turn's working folds, but not the compaction and the
    /// handoff in it.
    func testAHandoffStaysShowingInAFoldedTurn() {
        let app = launch(forgetting: false, mockup: "04-session-handoff-folded")
        func labelled(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        XCTAssertTrue(labelled("Handed off from Claude Opus 5.5 to GPT-5.5, 247k to 54k tokens").waitForExistence(timeout: wait))
        XCTAssertTrue(labelled("Context compacted · 84 → 12 messages").exists)
        let work = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'str_replace'")).firstMatch
        XCTAssertFalse(work.exists, "the work folds")
    }

    func testLongPromptOpensAtItsLastParagraph() {
        for size in [UIContentSizeCategory.large, .accessibilityLarge] {
            let app = launch(forgetting: false, textSize: size, mockup: "04-session-paste")
            let last = app.staticTexts["Compare all 120 phases."]
            XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: wait))
            // A long prompt renders lazily, so the first phase is off screen
            // and unbuilt until the reader scrolls back to it.
            XCTAssertFalse(app.staticTexts["Phase 1 — latency 🔎"].exists)
            let working = app.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH 'Working for'")
            ).firstMatch
            let bar = composerBar(app)
            var previous = CGRect.null
            eventually("the running header settles below the prompt and above the composer") {
                let frame = working.frame
                defer { previous = frame }
                return frame == previous && !frame.isEmpty && frame.minY >= last.frame.maxY && frame.maxY <= bar.frame.minY
            }
        }
    }

    func testHistoryJoinsARealPageAtTheReadingPosition() {
        let fake = FakeMachine.startHistory()
        fake.holdHistory()
        defer { fake.releaseHistory() }
        let app = launch(forgetting: true, textSize: .large)
        pair(app, fake.pairing(name: "devbox"))
        openSession(app, titled: "History")
        func question(_ n: Int) -> XCUIElement { app.staticTexts["Question \(n): what does this do?"] }
        XCTAssertTrue(question(59).waitForExistence(timeout: wait))
        XCTAssertFalse(question(50).exists)
        XCTAssertFalse(fake.historyWaiting())
        let anchor = app.staticTexts["Answer 54"]
        for _ in 0 ..< 15 where !fake.historyWaiting() {
            let y = anchor.exists ? anchor.frame.minY : nil
            app.scrollViews.firstMatch.swipeDown(velocity: .fast)
            if let y, anchor.exists, anchor.frame.minY <= y { break }
        }
        eventually("one history page requested") { fake.historyWaiting() }
        let jump = app.buttons["Jump to latest"]
        XCTAssertTrue(jump.wait(for: \.isHittable, toEqual: true, timeout: wait))
        jump.tap()
        XCTAssertTrue(question(59).wait(for: \.isHittable, toEqual: true, timeout: wait))
        for _ in 0 ..< 15 where !anchor.isHittable {
            let y = anchor.exists ? anchor.frame.minY : nil
            app.scrollViews.firstMatch.swipeDown(velocity: .fast)
            if let y, anchor.exists, anchor.frame.minY <= y { break }
        }
        XCTAssertTrue(anchor.isHittable)
        let y = anchor.frame.minY
        fake.releaseHistory()
        eventually("the retained answer stays in place") {
            anchor.exists && !anchor.frame.isEmpty && anchor.isHittable && abs(anchor.frame.minY - y) <= 1
        }
        XCTAssertFalse(question(0).exists)
        fake.deliver(session: "old", reply: "Delivered after paging.")
        for _ in 0 ..< 15 where !question(50).exists {
            app.scrollViews.firstMatch.swipeDown(velocity: .fast)
        }
        XCTAssertTrue(question(50).exists)
        XCTAssertFalse(question(0).exists)
        XCTAssertTrue(jump.wait(for: \.isHittable, toEqual: true, timeout: wait))
        jump.tap()
        XCTAssertTrue(app.staticTexts["Delivered after paging."].waitForExistence(timeout: wait))
        XCTAssertTrue(question(59).exists)
    }

    func testHistoryHoldsTheFirstStepWhenWorkGroupsJoin() {
        for first in [4, 3] {
            let app = launch(forgetting: false, textSize: .large, mockup: "04-session-history-work-\(first)")
            let load = app.buttons["Earlier messages"]
            XCTAssertTrue(load.wait(for: \.isHittable, toEqual: true, timeout: wait))
            if first == 3 { app.buttons["Read 2 files"].tap() }
            let step = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", "part-\(first).rs")
            ).firstMatch
            XCTAssertTrue(step.wait(for: \.isHittable, toEqual: true, timeout: wait))
            let y = step.frame.minY
            load.tap()
            XCTAssertTrue(app.buttons["Worked"].waitForExistence(timeout: wait))
            eventually("the original work step stays in place") { step.isHittable && abs(step.frame.minY - y) <= 1 }
        }
    }

    func testHistoryLeavesFoldedStepsClosedWhenWorkGroupsJoin() {
        let app = launch(forgetting: false, mockup: "04-session-history-work-3")
        let before = app.buttons["Read 2 files"]
        XCTAssertTrue(before.wait(for: \.isHittable, toEqual: true, timeout: wait))
        let y = before.frame.minY
        app.buttons["Earlier messages"].tap()
        let after = app.buttons["Read 4 files"]
        eventually("the folded group stays in place") { after.isHittable && abs(after.frame.minY - y) <= 1 }
        XCTAssertEqual(after.value as? String, "Folded")
    }

    func testHistoryKeepsTheOpenTurnWhenEarlierMessagesArrive() {
        let app = launch(forgetting: false, textSize: .large, mockup: "04-session-history")
        let field = app.textViews["Composer"]
        func reply(_ run: Int) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Run \(run) passed.")).firstMatch
        }
        func scrollBack(from run: Int, until reached: () -> Bool) {
            let keyboard = app.keyboards.firstMatch
            let anchor = reply(run)
            let nav = app.navigationBars.firstMatch
            let bar = composerBar(app)
            let draft = field.value as? String ?? ""
            for _ in 0 ..< 20 where !reached() {
                let y = anchor.exists ? anchor.frame.minY : nil
                let typing = keyboard.exists
                // The scroll view extends behind the keyboard. Recompute the
                // visible strip on each drag as the keyboard slides away.
                let inset = field.frame.height
                let top = nav.frame.maxY + inset
                let bottom = bar.frame.minY - inset
                XCTAssertGreaterThan(bottom, top)
                let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: top))
                start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: bottom - top)),
                            withVelocity: .fast, thenHoldForDuration: 0)
                XCTAssertEqual(field.value as? String ?? "", draft, "scrolling must not type into the draft")
                if let y, anchor.exists, anchor.frame.minY <= y, typing == keyboard.exists { break }
            }
        }

        XCTAssertTrue(reply(15).wait(for: \.isHittable, toEqual: true, timeout: wait))
        XCTAssertFalse(reply(10).exists)
        let retry = app.buttons["Retry loading earlier messages"]
        scrollBack(from: 11) { retry.isHittable }
        XCTAssertTrue(retry.wait(for: \.isHittable, toEqual: true, timeout: wait))
        let worked = app.buttons.matching(NSPredicate(format: "label == 'Worked'")).firstMatch
        worked.tap()
        let tool = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'run-11.log'")).firstMatch
        XCTAssertTrue(tool.wait(for: \.isHittable, toEqual: true, timeout: wait))
        let y = tool.frame.minY
        retry.tap()
        XCTAssertTrue(reply(6).waitForExistence(timeout: wait))
        eventually("the same open tool stays in place") {
            tool.isHittable && abs(tool.frame.minY - y) <= 1
        }
        XCTAssertFalse(reply(1).exists)
        field.tap()
        XCTAssertTrue(field.wait(for: \.hasKeyboardFocus, toEqual: true, timeout: wait))
        XCTAssertTrue(tool.isHittable)
        scrollBack(from: 6) { reply(1).exists }
        XCTAssertTrue(reply(1).waitForExistence(timeout: wait))
        XCTAssertFalse(app.buttons["Earlier messages"].exists)
        scrollBack(from: 1) { reply(1).isHittable }
        XCTAssertTrue(reply(1).wait(for: \.isHittable, toEqual: true, timeout: wait))
        let jump = app.buttons["Jump to latest"]
        XCTAssertTrue(jump.wait(for: \.isHittable, toEqual: true, timeout: wait))
        jump.tap()
        XCTAssertTrue(reply(15).wait(for: \.isHittable, toEqual: true, timeout: wait))
        scrollBack(from: 15) { reply(11).isHittable }
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Run 11 passed.'")).count, 1)
    }

    func testComposerFocusKeepsTheParagraphBeingRead() {
        checkComposerFocus(afterScrollingBack: true)
    }

    func testComposerFocusKeepsTheLatestParagraphAboveTheKeyboard() {
        checkComposerFocus(afterScrollingBack: false)
    }

    private func checkComposerFocus(afterScrollingBack: Bool) {
        let app = launch(forgetting: false, textSize: .large, mockup: "04-session-long")
        let bar = composerBar(app)
        let field = app.textViews["Composer"]
        let keyboard = app.keyboards.firstMatch
        let nav = app.navigationBars.firstMatch
        func paragraph(_ number: Int) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Paragraph \(number). ")).firstMatch
        }
        func waitUntilVisible(_ text: XCUIElement) {
            var previous = [CGFloat]()
            eventually("paragraph settled between the navigation bar and composer") {
                let frame = text.frame
                let top = nav.frame.maxY
                let bottom = bar.frame.minY
                let bounds = [top, frame.minY, frame.maxY, bottom]
                defer { previous = bounds }
                return bounds == previous && !frame.isEmpty && frame.minY >= top && frame.maxY <= bottom
            }
        }

        let last = paragraph(18)
        XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: wait))
        waitUntilVisible(last)
        let target = afterScrollingBack ? paragraph(9) : last
        if afterScrollingBack {
            XCTAssertTrue(target.exists)
            let top = nav.frame.maxY
            let startY = top + field.frame.height
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: startY))
            while target.frame.minY < top {
                let y = target.frame.minY
                let distance = min(startY - y, bar.frame.minY - startY)
                start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                            withVelocity: .slow, thenHoldForDuration: 0.3)
                if target.frame.minY <= y { break }
            }
            waitUntilVisible(target)
            XCTAssertGreaterThan(last.frame.minY, bar.frame.minY)
        }

        XCTAssertFalse(field.hasKeyboardFocus || keyboard.exists)
        field.tap()
        XCTAssertTrue(field.wait(for: \.hasKeyboardFocus, toEqual: true, timeout: wait))
        XCTAssertTrue(keyboard.waitForExistence(timeout: wait))
        waitUntilVisible(target)
        XCTAssertTrue(field.hasKeyboardFocus && keyboard.frame.intersects(app.frame))
        XCTAssertLessThanOrEqual(bar.frame.maxY, keyboard.frame.minY)
        let jump = app.buttons["Jump to latest"]
        if afterScrollingBack {
            XCTAssertTrue(jump.wait(for: \.isHittable, toEqual: true, timeout: wait))
            XCTAssertLessThanOrEqual(jump.frame.maxY, bar.frame.minY)
            jump.tap()
            waitUntilVisible(last)
            XCTAssertTrue(field.hasKeyboardFocus)
        }
        XCTAssertTrue(jump.waitForNonExistence(timeout: wait))
    }

    func testLongSenderMessageFoldsAboveItsAttachments() {
        let app = launch(forgetting: false, mockup: "04-session-long-message")

        let chip = app.buttons["Review the mobile release candidate build"]
        let preview = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Compare the latest build")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: wait))
        XCTAssertTrue(chip.isHittable)
        XCTAssertGreaterThanOrEqual(preview.frame.minY, chip.frame.maxY)
        XCTAssertGreaterThanOrEqual(preview.frame.width, chip.frame.width)
        XCTAssertTrue(app.buttons["The build is ready."].isHittable, "the next message fits below the folded paragraph")

        let images = app.buttons.matching(NSPredicate(format: "label == %@", "Attached image"))
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Send the final report before lunch."))
        XCTAssertEqual(images.count, 0)
        preview.tap()
        let collapse = app.buttons["Collapse message"]
        XCTAssertTrue(collapse.waitForExistence(timeout: wait))
        XCTAssertFalse(preview.exists)
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(paragraph.count, 1)
        collapse.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: wait))
        XCTAssertEqual(images.count, 0)
    }

    /// A prompt another session sent is a rail row with its sender's chip,
    /// not the person's bubble. The row opens the whole message; the chip
    /// opens the sender, while a prompt typed here still draws as a bubble.
    func testAMessageAnotherSessionSentShowsAsARailRow() {
        withFakeMachine { fake in
            fake.saveSession(id: "lead", title: "Ship the release")
            let app = follow(fake)
            fake.deliverMessage(
                session: "s1",
                origin: .session(id: "lead", on: nil, title: "Ship the release"),
                text: "## Merge #12 next\n\nThe whole message stays available.",
                reply: "Noted."
            )

            let row = app.buttons["Merge #12 next"]
            XCTAssertTrue(row.waitForExistence(timeout: wait), "the message is a row: \(app.debugDescription)")
            let chip = app.buttons["Ship the release"]
            XCTAssertTrue(chip.exists, "the row names its sender")
            XCTAssertFalse(app.staticTexts["The whole message stays available."].exists, "the message starts folded")

            row.tap()
            XCTAssertTrue(
                app.staticTexts["The whole message stays available."].waitForExistence(timeout: wait),
                "the whole message opened: \(app.debugDescription)"
            )

            fake.deliverMessage(
                session: "s1",
                origin: .other,
                text: "- ```\n  first code\n  ```\n\n  Then pick the train\n- Next",
                reply: "Noted again."
            )
            XCTAssertTrue(
                app.buttons["first code Then pick the train"].waitForExistence(timeout: wait),
                "an unnamed sender's first list item leads as its whole plain text, code first: \(app.debugDescription)"
            )

            send(app, "move")
            XCTAssertTrue(app.staticTexts["Moved."].waitForExistence(timeout: wait), "the reply: \(app.debugDescription)")
            let own = app.staticTexts["move"]
            XCTAssertTrue(own.waitForExistence(timeout: wait), "the person's prompt")
            XCTAssertGreaterThan(own.frame.minX, app.frame.midX, "the person's own prompt is still a trailing bubble")

            XCTAssertTrue(chip.wait(for: \.isHittable, toEqual: true, timeout: wait), "the sender chip takes a tap")
            chip.tap()
            XCTAssertTrue(app.navigationBars["Ship the release"].waitForExistence(timeout: wait), "the sender opened")
            eventually("the sender is followed") { fake.followers(session: "lead") == 1 }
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
        executionTimeAllowance = 180 * Double(composerTextSizes.count)
        // The one-line field's height at the size before: each larger size
        // makes it taller, so the size took.
        var smaller: CGFloat = 0
        for size in composerTextSizes {
            withFakeMachine { fake in
                let app = follow(fake, textSize: size)
                let bar = composerBar(app)
                let field = app.textViews["Composer"]
                let opening = "flaky"
                compose(app, opening)
                var sendButton = onlyAction("Send", in: bar, "\(size)")
                XCTAssertTrue(sendButton.wait(for: \.isEnabled, toEqual: true, timeout: wait), "connected, it sends")

                let line = bar.frame
                XCTAssertGreaterThan(line.height, smaller, "\(size): the text size took")
                smaller = line.height
                assertConcentric(sendButton, in: bar, "\(size): Send")
                keep(app, "composer-one-line-\(size.rawValue)")

                let continuation = "\nwith\nlines"
                typeText(continuation, into: field)
                eventually("\(size): three lines") { bar.frame.height > line.height + 1 }
                sendButton = onlyAction("Send", in: bar, "\(size)")
                assertConcentric(sendButton, in: bar, "\(size): Send, three lines", oneLine: false)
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

    /// A lazy multi-turn transcript still opens at its newest reply even at
    /// AX5, once its Markdown finishes laying out.
    func testMultiTurnSessionOpensAtBottomAtLargeTextSize() {
        let app = launch(forgetting: false, textSize: .accessibilityExtraExtraExtraLarge, mockup: "04-session-history")
        let last = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Run 15 passed.'")).firstMatch
        XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: wait))
        let bar = composerBar(app)
        eventually("the latest reply settles above the composer") {
            let frame = last.frame
            return !frame.isEmpty && frame.maxY <= bar.frame.minY
        }
    }
}
