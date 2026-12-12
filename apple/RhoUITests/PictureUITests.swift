import RhoMobileCore
import XCTest

/// What a reply's Markdown shows the user, in the ordinary app paired with
/// a fake machine (`Harness.swift`): pictures read from the session's
/// machine, which open full screen, the images a tool call returned, and
/// tables.
@MainActor
final class PictureUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    /// The fake daemon's "pictures" reads an image with `read_file`, then
    /// names two files: `plot.png`, in the session's folder on the
    /// machine, shows in the reply, and `missing.png` says there's no file
    /// there. A tap on the plot opens it full screen, and Close goes back.
    /// Opened, the `read_file` step shows the image it returned, which
    /// opens full screen too.
    func testAReplysPictureShowsAndOpensFullScreen() {
        withFakeMachine { fake in
            fake.savePicturesSession(id: "pics", title: "pictures")
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            openSession(app, titled: "pictures")
            eventually("the session is followed") { fake.followers(session: "pics") == 1 }
            send(app, "pictures")

            // Textual's attachments don't reach the accessibility tree;
            // the message exposes each as a button that opens it.
            let plot = app.buttons["The plot, a square on blue"]
            XCTAssertTrue(plot.waitForExistence(timeout: wait), "the reply's picture: \(app.debugDescription)")
            holds(plot, "value == nil OR value == ''", "the plot shows")
            let missing = app.buttons["A missing chart"]
            XCTAssertTrue(missing.waitForExistence(timeout: wait), "the missing picture")
            holds(missing, "value == %@", "it says why", "There's no file there.")

            // Textual draws the picture where XCTest sees no element: it is
            // the reply's second block, under the line "Here is the plot:".
            let reply = app.otherElements.matching(identifier: "Message")
                .containing(NSPredicate(format: "label == 'Here is the plot:'"))
                .firstMatch
            XCTAssertTrue(reply.exists, "the plot's reply")
            reply.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 110)).tap()
            closeFullScreen(app, "the plot")

            let worked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Worked for'")).firstMatch
            XCTAssertTrue(worked.waitForExistence(timeout: wait), "the turn's header")
            worked.tap()
            let read = app.buttons.matching(NSPredicate(format: "label CONTAINS 'read_file'")).firstMatch
            XCTAssertTrue(read.waitForExistence(timeout: wait), "the read: \(app.debugDescription)")
            read.tap()
            let image = app.buttons["Image"]
            XCTAssertTrue(image.waitForExistence(timeout: wait), "the image it returned: \(app.debugDescription)")
            image.tap()
            closeFullScreen(app, "the read's image")
        }
    }

    func testAProcessNoticeFoldsToOneLineAtAccessibilitySize() {
        let app = XCUIApplication()
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: wait))
        app.launchArguments = [
            "-mockup", "04-session-command-notice",
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityLarge.rawValue,
        ]
        app.launch()

        let started = app.buttons["Started"]
        let command = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Completed · set -e;'")).firstMatch
        XCTAssertTrue(command.waitForExistence(timeout: wait))
        XCTAssertTrue(started.exists)
        let oneLine = started.frame.height
        XCTAssertEqual(command.frame.height, oneLine, accuracy: 1)
        command.tap()
        holds(command, "value == 'Open'", "the command opens")
        XCTAssertTrue(command.label.contains("Tally complete"))
        XCTAssertGreaterThan(command.frame.height, oneLine)
        let detail = app.descendants(matching: .any)["notice-detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: wait))
        command.tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: wait))
        holds(command, "value == 'Folded'", "the command folds again")
        XCTAssertEqual(command.frame.height, oneLine, accuracy: 1)
    }

    func testAnEditOpensAndFoldsAtAccessibilitySize() {
        withFakeMachine { fake in
            let app = follow(fake, textSize: .accessibilityLarge)
            send(app, "move")
            XCTAssertTrue(app.staticTexts["Moved."].waitForExistence(timeout: wait))
            let worked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Worked for'")).firstMatch
            XCTAssertTrue(worked.waitForExistence(timeout: wait))
            worked.tap()

            let edit = app.buttons.matching(NSPredicate(format: "label CONTAINS 'apply_patch'")).firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: wait))
            XCTAssertTrue(edit.label.contains("+1"))
            XCTAssertTrue(edit.label.contains("−1"))
            edit.tap()
            let added = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'hello, moved'")).firstMatch
            XCTAssertTrue(added.waitForExistence(timeout: wait), "the added line in the patch")
            edit.tap()
            XCTAssertTrue(added.waitForNonExistence(timeout: wait))
            holds(edit, "value == 'Folded'", "the edit folds without closing the turn")
        }
    }

    /// Markdown keeps prices as prose rather than math, its prose selects
    /// for copying, and a picture linked to its own file opens that file
    /// full screen rather than the dead relative link.
    func testAReplyKeepsPricesAndOpensSelfLinkedPictures() {
        withFakeMachine { fake in
            fake.savePicturesSession(id: "pics", title: "pictures")
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            openSession(app, titled: "pictures")
            eventually("the session is followed") { fake.followers(session: "pics") == 1 }
            fake.deliver(session: "pics", reply: "Costs $10 or $20.\n\n$$ x = 1 $$\n\n[![The plot, a square on blue](plot.png)](plot.png)")

            XCTAssertTrue(
                app.staticTexts["Costs $10 or $20."].waitForExistence(timeout: wait),
                "the prices stay prose: \(app.debugDescription)"
            )
            let literalMath = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '$$'")).firstMatch
            XCTAssertFalse(literalMath.exists, "the display equation is not literal TeX: \(app.debugDescription)")
            // The link's visible text is the picture's alt text; `plot.png`
            // is its accessibility identifier.
            let plot = app.links["The plot, a square on blue"]
            XCTAssertTrue(plot.waitForExistence(timeout: wait), "the self-linked picture: \(app.debugDescription)")
            // On iOS 26 XCTest can't hit-test the link through Textual's
            // text-selection overlay (its hit point is {-1, -1}), although
            // that overlay is what receives a user's tap. Tap the visible
            // link's centre by coordinate.
            plot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            closeFullScreen(app, "the self-linked picture")

            // Text selects, as the desktop transcript's does, so the user
            // can copy it.
            let text = app.staticTexts["Costs $10 or $20."]
            text.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
                .press(
                    forDuration: 0.6,
                    thenDragTo: text.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
                )
            XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: wait), "Copy shows: \(app.debugDescription)")
        }
    }

    /// A reply's table shows its cells as text, the header's and the rows'.
    func testAReplysTableShows() {
        withFakeMachine { fake in
            let app = follow(fake)
            fake.deliver(
                session: "s1",
                reply: """
                Here is the table.

                | Node | Reached |
                | --- | --- |
                | `a5` | yes |
                | `b5` | no |
                """
            )
            for cell in ["Node", "Reached", "b5", "no"] {
                XCTAssertTrue(
                    app.staticTexts[cell].firstMatch.waitForExistence(timeout: wait),
                    "the table's \(cell): \(app.debugDescription)"
                )
            }
        }
    }

    /// A table wider than the screen scrolls sideways, so its columns keep
    /// their text instead of squeezing into the width they have.
    func testAWideTableScrollsSideways() {
        withFakeMachine { fake in
            let app = follow(fake)
            fake.deliver(
                session: "s1",
                reply: """
                Here is the table.

                | Build | Commit | Result | First failure | Duration | Owner | Notes |
                |---:|:---:|---|---|---:|---|---|
                | 410 | `a91f2c0` | passed | none in fifty consecutive runs | 1.9 s | release | ordinary steady-state case |
                | 412 | `e77b19d` | failed | heartbeat waits past the deadline before redial | 5.4 s | runtime | redial starts too late |
                """
            )
            let build = app.staticTexts["Build"]
            XCTAssertTrue(build.waitForExistence(timeout: wait), "the table's first header: \(app.debugDescription)")
            let before = build.frame
            let row = build.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            row.withOffset(CGVector(dx: 300, dy: 0))
                .press(forDuration: 0.2, thenDragTo: row.withOffset(CGVector(dx: 20, dy: 0)))

            let owner = app.staticTexts["Owner"]
            XCTAssertTrue(owner.waitForExistence(timeout: wait), "the far column exists: \(app.debugDescription)")
            eventually("the table scrolled sideways") { build.frame.minX < before.minX }
            // As with the link above, iOS 26 reports text inside Textual's
            // selection overlay as unhittable even when it is visible.
            eventually("the far column scrolls in") {
                owner.frame.minX >= app.frame.minX && owner.frame.maxX <= app.frame.maxX
            }
        }
    }

    /// Waits for the full screen picture, then closes it.
    private func closeFullScreen(_ app: XCUIApplication, _ what: String) {
        let full = app.descendants(matching: .any)["Full screen picture"]
        XCTAssertTrue(full.waitForExistence(timeout: wait), "\(what) opens full screen: \(app.debugDescription)")
        app.buttons["Close"].tap()
        XCTAssertTrue(full.waitForNonExistence(timeout: wait), "Close goes back")
    }

    /// Waits for `element` to match `format`.
    private func holds(_ element: XCUIElement, _ format: String, _ what: String, _ arguments: CVarArg...) {
        let holds = XCTNSPredicateExpectation(predicate: NSPredicate(format: format, argumentArray: arguments), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [holds], timeout: wait), .completed, "\(what): \(element.debugDescription)")
    }
}
