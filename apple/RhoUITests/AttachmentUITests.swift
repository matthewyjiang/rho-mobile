import RhoMobileCore
import XCTest

/// Composer attachments in the ordinary app paired with a fake machine:
/// pasted images join the composer, one can be removed, and what is sent
/// shows in the user's message.
@MainActor
final class AttachmentUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 240
    }

    func testPastedAttachmentsCanBeRemovedAndSent() {
        withFakeMachine { fake in
            let app = follow(fake)
            let image = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { context in
                UIColor.systemBlue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
            }
            UIPasteboard.general.images = [image, image]

            let hitArea: CGFloat = 44
            let attach = app.buttons["Attach"]
            XCTAssertTrue(attach.waitForExistence(timeout: wait), "the attachment menu: \(app.debugDescription)")
            XCTAssertGreaterThanOrEqual(attach.frame.width, hitArea, "the paperclip target is wide enough")
            XCTAssertGreaterThanOrEqual(attach.frame.height, hitArea, "the paperclip target is tall enough")
            attach.tap()
            let paste = app.buttons["Paste"]
            XCTAssertTrue(paste.waitForExistence(timeout: wait), "Paste in the menu")
            keep(app, "attachment-menu")
            paste.tap()
            // XCTest can return from the menu tap before Springboard's
            // paste alert is in its hierarchy. Answer it whenever
            // it appears while the attachments load.
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allowPaste = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch
            let removals = app.buttons.matching(NSPredicate(format: "label == 'Remove Pasted image'"))
            eventually("both pasted images are attached") {
                if allowPaste.exists { allowPaste.tap() }
                return removals.count == 2
            }
            let firstRemove = removals.element(boundBy: 0)
            XCTAssertGreaterThanOrEqual(firstRemove.frame.width, hitArea, "the remove target is wide enough")
            XCTAssertGreaterThanOrEqual(firstRemove.frame.height, hitArea, "the remove target is tall enough")
            keep(app, "attachment-thumbnails")
            firstRemove.tap()
            eventually("one attachment is removed") { removals.count == 1 }

            compose(app, "with attachment")
            let send = app.buttons["Send"]
            XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: wait), "the attachment sends")
            send.tap()
            eventually("the prompt reached the daemon") { fake.prompts(session: "s1") == 1 }
            XCTAssertTrue(
                app.staticTexts["with attachment"].waitForExistence(timeout: wait),
                "the sent message: \(app.debugDescription)"
            )
            let tile = app.buttons["Attached image"]
            XCTAssertTrue(tile.waitForExistence(timeout: wait), "the sent image: \(app.debugDescription)")
            let shown = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == nil OR value == ''"),
                object: tile
            )
            XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: wait), .completed, "the sent image shows")
            keep(app, "attachment-sent")
        }
    }
}
