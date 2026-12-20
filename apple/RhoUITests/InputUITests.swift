import RhoMobileCore
import XCTest

/// What a session asks the user, answered in the ordinary app, paired with
/// a fake machine (`Harness.swift`): the fake daemon's turn goes on with
/// the answer it got and says what it was ("you chose …").
@MainActor
final class InputUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        // A hang watchdog, not a performance budget: CI's simulator event
        // synthesis can take minutes.
        executionTimeAllowance = 300
    }

    func testApprovalDisplaysLiteralCommandAndDescription() {
        let app = launch(forgetting: false, textSize: .large, mockup: "05-approval-literal")
        XCTAssertTrue(app.staticTexts["Run `echo '[docs](https://example.org)'`?"].waitForExistence(timeout: wait))
        XCTAssertTrue(app.staticTexts["**Review** [target](https://example.org)"].exists)
        XCTAssertFalse(app.links.matching(NSPredicate(format: "label IN %@", ["docs", "target"])).firstMatch.exists)
    }

    func testReviewRequestKeepsTheUnsentDraft() {
        let app = launch(forgetting: false, textSize: .large, mockup: "05-approval-composing")
        let field = app.descendants(matching: .any)["Composer"]
        let review = app.buttons["Review request"]
        XCTAssertTrue(review.wait(for: \.isHittable, toEqual: true, timeout: wait))
        XCTAssertTrue(field.hasKeyboardFocus)
        XCTAssertFalse(app.buttons["Allow once"].exists)
        XCTAssertTrue(app.staticTexts["Needs you"].exists)
        review.tap()
        XCTAssertTrue(app.buttons["Allow once"].wait(for: \.isHittable, toEqual: true, timeout: wait))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: wait))
        XCTAssertEqual(field.value as? String, "Try the reconnect test")
        XCTAssertFalse(app.staticTexts["Needs you"].exists)
    }

    /// Every prompt asks to run `ls`: allowed once, then denied with a
    /// reason typed from Deny.
    func testAnApprovalIsAllowedOnceThenDeniedWithAReason() {
        withFakeMachine { fake in
            let app = follow(fake)

            ask(app, "list files")
            // The agent's text as written, backticks and all.
            XCTAssertTrue(app.staticTexts["Run `ls`?"].exists, "the title: \(app.debugDescription)")
            app.buttons["Allow once"].tap()
            XCTAssertTrue(app.staticTexts["you chose allow_once"].waitForExistence(timeout: wait), "allowed: \(app.debugDescription)")
            XCTAssertFalse(app.buttons["Allow once"].exists, "the card went")

            ask(app, "list them again")
            app.buttons["Deny"].tap()
            let reason = app.textFields["Text box"]
            XCTAssertTrue(reason.waitForExistence(timeout: wait), "Deny opens the reason: \(app.debugDescription)")
            XCTAssertFalse(app.buttons["Allow once"].exists, "the reason replaces the answers")
            // Deny gives the reason the keyboard.
            typeText("too risky", into: reason)
            app.buttons["Deny"].tap()
            XCTAssertTrue(
                app.staticTexts["you chose deny: too risky"].waitForExistence(timeout: wait),
                "denied with the reason: \(app.debugDescription)"
            )
            XCTAssertFalse(app.buttons["Deny"].exists, "the card went")
        }
    }

    /// A reason typed for Deny outlasts its card while the composer has
    /// the keyboard, and goes with the denial once the card is back.
    func testADenialsReasonOutlastsTheComposer() {
        withFakeMachine { fake in
            let app = follow(fake)
            ask(app, "list files")
            app.buttons["Deny"].tap()
            let reason = app.textFields["Text box"]
            XCTAssertTrue(reason.waitForExistence(timeout: wait), "Deny opens the reason: \(app.debugDescription)")
            typeText("too risky", into: reason)

            app.textFields["Composer"].tap()
            XCTAssertTrue(reason.waitForNonExistence(timeout: wait), "the composer's keyboard hides the card")
            // Dragged from the transcript down past the keyboard.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            XCTAssertTrue(reason.waitForExistence(timeout: wait), "the card is back: \(app.debugDescription)")
            XCTAssertEqual(reason.value as? String, "too risky")
            app.buttons["Deny"].tap()
            XCTAssertTrue(
                app.staticTexts["you chose deny: too risky"].waitForExistence(timeout: wait),
                "denied with the reason: \(app.debugDescription)"
            )
        }
    }

    /// The prompt "questions" asks a single-choice and a multiple-choice
    /// question, answered together in the card's sheet.
    func testAMultiQuestionFormIsAnswered() {
        withFakeMachine { fake in
            let app = follow(fake)

            ask(app, "questions")
            app.buttons["Answer"].tap()
            let sheet = app.navigationBars["2 questions"]
            XCTAssertTrue(sheet.waitForExistence(timeout: wait), "the form: \(app.debugDescription)")
            let send = sheet.buttons["Send"]
            XCTAssertFalse(send.isEnabled, "the language is required")
            let rust = choice(app, "Rust")
            XCTAssertEqual(rust.value as? String, "Single choice")
            rust.tap()
            XCTAssertTrue(rust.isSelected)
            choice(app, "Go").tap()
            XCTAssertFalse(rust.isSelected, "Go replaces Rust")
            let clippy = choice(app, "Clippy")
            XCTAssertEqual(clippy.value as? String, "Multiple choice")
            clippy.tap()
            XCTAssertTrue(choice(app, "Tests").isSelected, "Clippy keeps the suggested Tests selection")
            XCTAssertTrue(send.isEnabled, "every required question answered")
            send.tap()

            let reply = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'you answered'")).firstMatch
            XCTAssertTrue(reply.waitForExistence(timeout: wait), "answered: \(app.debugDescription)")
            XCTAssertEqual(reply.label, "you answered checks=clippy,test; lang=go")
            XCTAssertFalse(sheet.exists, "the sheet went with its card")
            XCTAssertFalse(app.buttons["Answer"].exists, "the card went")
        }
    }

    /// The prompt "plan" asks to carry out a plan: read in its sheet, and
    /// sent back with feedback.
    func testAPlanIsSentBackWithFeedback() {
        withFakeMachine { fake in
            let app = follow(fake)
            ask(app, "plan")
            app.buttons["Review plan"].tap()
            let feedback = app.textFields["Text box"]
            XCTAssertTrue(feedback.waitForExistence(timeout: wait), "the plan's sheet: \(app.debugDescription)")
            feedback.tap()
            typeText("split step 2", into: feedback)
            app.buttons["Keep planning"].tap()
            XCTAssertTrue(
                app.staticTexts["you chose keep_planning: split step 2"].waitForExistence(timeout: wait),
                "sent back with the feedback: \(app.debugDescription)"
            )
            XCTAssertFalse(app.buttons["Review plan"].exists, "the card went")
        }
    }

    /// A plan's preview ends on a whole line at accessibility text sizes:
    /// its line limit, not the header's pixel height, decides how many
    /// lines fit, so nothing clips it mid-line.
    func testAPlanPreviewEndsOnAWholeLineAtAccessibilitySizes() {
        executionTimeAllowance = 300 * 2
        for size in [UIContentSizeCategory.accessibilityLarge, .accessibilityExtraExtraExtraLarge] {
            withFakeMachine { fake in
                let app = follow(fake, textSize: size)
                ask(app, "plan")
                let review = app.buttons["Review plan"]
                XCTAssertTrue(review.waitForExistence(timeout: wait), "the plan card: \(app.debugDescription)")
                let preview = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Read the parser'")).firstMatch
                XCTAssertTrue(preview.waitForExistence(timeout: wait), "the preview: \(app.debugDescription)")
                // Clipped mid-line, the text's frame runs past its visible
                // region into the answers under it.
                XCTAssertLessThanOrEqual(
                    preview.frame.maxY, review.frame.minY + 1,
                    "the preview ends on a whole line above the answers at \(size.rawValue): \(app.debugDescription)"
                )
            }
        }
    }

    /// A request answered elsewhere, as on the desktop, goes from the
    /// phone.
    func testARequestAnsweredElsewhereGoes() {
        withFakeMachine { fake in
            let app = follow(fake)

            ask(app, "list files")
            fake.declineElsewhere(session: "s1")
            XCTAssertTrue(app.staticTexts["you declined"].waitForExistence(timeout: wait), "declined: \(app.debugDescription)")
            XCTAssertFalse(app.buttons["Allow once"].exists, "the card went")
        }
    }

    /// Sends `prompt`, whose turn asks something: the keyboard goes, and
    /// the card shows above the composer.
    private func ask(_ app: XCUIApplication, _ prompt: String) {
        send(app, prompt)
        let answer = app.buttons.matching(NSPredicate(format: "label IN %@", ["Allow once", "Answer", "Review plan"])).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: wait), "the card: \(app.debugDescription)")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: wait), "the keyboard went")
    }

    /// The questions form's row for the choice labeled `label`.
    private func choice(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: wait), "\(label): \(app.debugDescription)")
        return row
    }
}
