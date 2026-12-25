import RhoMobileCore
import UniformTypeIdentifiers
import XCTest

/// Composer attachments in the ordinary app paired with a fake machine:
/// pasted files and images join the composer, one can be removed, and what
/// is sent shows in the user's message.
@MainActor
final class AttachmentUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    /// The paperclip is the leading control concentric with the composer's
    /// leading end, on one line and below the attachment strip, at the
    /// default text size and AX5.
    func testThePaperclipStaysConcentricAtTheLeadingEnd() {
        executionTimeAllowance = 180 * Double(composerTextSizes.count)
        let image = pastedImage()
        for size in composerTextSizes {
            withFakeMachine { fake in
                let app = follow(fake, textSize: size)
                let bar = composerBar(app)
                let field = app.textViews["Composer"]
                XCTAssertTrue(field.waitForExistence(timeout: wait))
                XCTAssertEqual(field.label, "Ask Rho to do something")
                assertConcentric(bar.buttons["Send"], in: bar, "\(size): empty Send")
                let emptyHeight = bar.frame.height
                keep(app, "composer-empty-\(size.rawValue)")

                UIPasteboard.general.images = [image]
                compose(app, "x")

                var attach = bar.buttons["Attach"]
                XCTAssertTrue(attach.waitForExistence(timeout: wait), "\(size): the attachment menu")
                assertConcentric(attach, in: bar, "\(size): Attach", edge: .leading)
                XCTAssertEqual(bar.frame.height, emptyHeight, accuracy: 1, "\(size): the hint takes one line")
                keep(app, "paperclip-one-line-\(size.rawValue)")

                attach.tap()
                let paste = app.buttons["Paste"]
                XCTAssertTrue(paste.waitForExistence(timeout: wait), "\(size): Paste in the menu")
                paste.tap()
                XCTAssertTrue(
                    app.buttons["Remove Pasted image"].waitForExistence(timeout: wait),
                    "\(size): the attachment strip: \(app.debugDescription)"
                )
                attach = bar.buttons["Attach"]
                XCTAssertTrue(attach.waitForExistence(timeout: wait), "\(size): the attachment menu below the strip")
                assertConcentric(attach, in: bar, "\(size): Attach below the strip", edge: .leading, oneLine: false)
                XCTAssertGreaterThan(field.frame.width, bar.frame.width / 2, "\(size): most of the bar is for writing")
                keep(app, "paperclip-strip-\(size.rawValue)")

                let remove = app.buttons["Remove Pasted image"]
                XCTAssertTrue(remove.isHittable, "\(size): the remove control is reachable while editing")
                let preview = app.buttons["Preview Pasted image"]
                XCTAssertTrue(preview.waitForExistence(timeout: wait))
                XCTAssertFalse(preview.frame.intersects(remove.frame))
                preview.tap()
                let picture = app.descendants(matching: .any)["Full screen picture"]
                XCTAssertTrue(picture.waitForExistence(timeout: wait))
                keep(app, "pending-image-\(size.rawValue)")
                app.buttons["Close"].tap()
                XCTAssertTrue(picture.waitForNonExistence(timeout: wait))
                XCTAssertEqual(field.value as? String, "x")
                remove.tap()
                XCTAssertTrue(remove.waitForNonExistence(timeout: wait), "\(size): the attachment is removed")
                assertConcentric(attach, in: bar, "\(size): Attach after removal", edge: .leading)
                XCTAssertEqual(field.value as? String, "x", "\(size): removal preserves the draft")
            }
        }
    }

    func testPastedFileURLsCanBeAttached() {
        withFakeMachine { fake in
            let app = follow(fake)
            let objectURL = FileManager.default.temporaryDirectory.appendingPathComponent("paste-object.txt")
            let dataURL = FileManager.default.temporaryDirectory.appendingPathComponent("paste-data.txt")
            try? "object".write(to: objectURL, atomically: true, encoding: .utf8)
            try? "data".write(to: dataURL, atomically: true, encoding: .utf8)
            UIPasteboard.general.setItems([
                [UTType.fileURL.identifier: objectURL],
                [UTType.fileURL.identifier: dataURL.dataRepresentation],
            ])

            let attach = app.buttons["Attach"]
            XCTAssertTrue(attach.waitForExistence(timeout: wait), "the attachment menu: \(app.debugDescription)")
            attach.tap()
            let paste = app.buttons["Paste"]
            XCTAssertTrue(paste.waitForExistence(timeout: wait), "Paste in the menu")
            paste.tap()
            XCTAssertTrue(
                app.buttons["Remove paste-object.txt"].waitForExistence(timeout: wait),
                "the object file URL: \(app.debugDescription)"
            )
            XCTAssertTrue(
                app.buttons["Remove paste-data.txt"].waitForExistence(timeout: wait),
                "the data file URL: \(app.debugDescription)"
            )
        }
    }

    func testPastedAttachmentsCanBeRemovedAndSent() {
        // On iOS 27 CI, pairing and opening took 152 s and Send came at
        // 178 s. Leave a minute for the message, tile and image checks.
        executionTimeAllowance = 240
        withFakeMachine { fake in
            let app = follow(fake)
            let image = pastedImage()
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
            let removals = app.buttons.matching(NSPredicate(format: "label == 'Remove Pasted image'"))
            eventually("both pasted images are attached") { removals.count == 2 }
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
        }
    }

    /// An image the pasteboard carries: its contents do not matter here.
    private func pastedImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        }
    }
}
