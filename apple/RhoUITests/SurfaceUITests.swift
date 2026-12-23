import RhoMobileCore
import XCTest

/// The forms a `ui` call shows, filled in and sent from the ordinary app,
/// paired with a fake machine (`Harness.swift`), whose turn answers with
/// the name of the action it got ("you sent …").
@MainActor
final class SurfaceUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        // A hang watchdog, not a performance budget: CI's simulator event
        // synthesis can take minutes.
        executionTimeAllowance = 300
    }

    func testAFormIsFilledInAndSent() {
        withFakeMachine { fake in
            let app = follow(fake)
            send(app, "ui")
            let deploy = app.buttons["Deploy"]
            XCTAssertTrue(deploy.waitForExistence(timeout: wait), "the form: \(app.debugDescription)")
            XCTAssertFalse(deploy.isEnabled, "it needs a name")

            // The form is taller than the screen, which opened at its foot.
            let name = app.textFields["Service"]
            scroll(app, to: name)
            name.tap()
            typeText("api", into: name)
            XCTAssertTrue(name.isHittable, "the field stays in view as it is typed in")
            XCTAssertTrue(app.staticTexts["Name the service to deploy"].waitForNonExistence(timeout: wait))
            keep(app, "surface-form-typing")
            name.typeText("\n")
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: wait), "Return puts the keyboard away")

            let production = app.buttons["Production"]
            scroll(app, to: production)
            production.tap()
            XCTAssertTrue(production.wait(for: \.isSelected, toEqual: true, timeout: wait))
            XCTAssertFalse(app.buttons["Staging"].isSelected, "one or the other")

            scroll(app, to: deploy)
            XCTAssertTrue(deploy.isEnabled)
            deploy.tap()
            XCTAssertTrue(app.staticTexts["you sent deploy"].waitForExistence(timeout: wait), "sent: \(app.debugDescription)")
        }
    }

    func testAFormTheSessionNoLongerHasCloses() {
        withFakeMachine { fake in
            let app = follow(fake)
            send(app, "ui")
            // The fake refuses this one's action.
            let stale = app.buttons["Stale"]
            XCTAssertTrue(stale.waitForExistence(timeout: wait), "the form: \(app.debugDescription)")
            scroll(app, to: stale)
            stale.tap()
            let closed = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Form closed: '")).firstMatch
            XCTAssertTrue(closed.waitForExistence(timeout: wait), "it says so: \(app.debugDescription)")
            XCTAssertFalse(app.buttons["Cancel"].isEnabled, "it takes no more")
        }
    }

    func testAGallerysTabsPictureAndModalOpen() {
        withFakeMachine { fake in
            let app = follow(fake)
            send(app, "gallery")
            let modal = app.buttons["Open a modal"]
            XCTAssertTrue(modal.waitForExistence(timeout: wait), "the gallery: \(app.debugDescription)")
            scroll(app, to: modal)
            modal.tap()
            XCTAssertTrue(app.staticTexts["A modal's content, shown in a dialog."].waitForExistence(timeout: wait))
            keep(app, "surface-modal")
            app.buttons["Close"].tap()

            let media = app.segmentedControls.buttons["Media"]
            scroll(app, to: media)
            media.tap()
            // A button once it has loaded, as a tap opens it.
            let picture = app.buttons["A test chart"]
            XCTAssertTrue(picture.waitForExistence(timeout: wait), "the picture: \(app.debugDescription)")
            keep(app, "surface-media")
        }
    }

    /// Drags the transcript until `element` takes a tap. Along its margin,
    /// and above the keyboard: a swipe across the middle can land on a
    /// control, on the composer, or on the keys, which type with it.
    private func scroll(_ app: XCUIApplication, to element: XCUIElement) {
        let window = app.windows.firstMatch
        let upper = window.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.2))
        let lower = window.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.45))
        for _ in 0 ..< 25 where !element.isHittable {
            if element.frame.midY < window.frame.height * 0.3 {
                upper.press(forDuration: 0.05, thenDragTo: lower)
            } else {
                lower.press(forDuration: 0.05, thenDragTo: upper)
            }
        }
        XCTAssertTrue(element.isHittable, "\(element) comes into view: \(app.debugDescription)")
    }
}
