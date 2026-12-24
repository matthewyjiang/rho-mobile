import RhoMobileCore
import XCTest

/// One horizontal end of the composer's field.
enum ComposerEnd {
    case leading
    case trailing
}

/// The default text size and AX5: the control geometry is proportional to
/// the end at every size, so the two ends of the range stand for those
/// between.
let composerTextSizes: [UIContentSizeCategory] = [.large, .accessibilityExtraExtraExtraLarge]

/// What the UI tests share: the ordinary app, launched as the user opens
/// it, and rho-ui-core's fake daemon behind its fake bridge, which this
/// runner starts on 127.0.0.1 (`FakeMachine`, only in a `--test-support`
/// build of the XCFramework), so the app reaches it over a real socket, as
/// it reaches a machine on the tailnet.
@MainActor
extension XCTestCase {
    /// How long the app gets to pair, connect, or show what a test waits
    /// for.
    var wait: TimeInterval { 20 }

    /// Runs `body` with a fake machine, which lasts until `body` ends: the
    /// app may reach it after the test's last use of it.
    func withFakeMachine(_ body: (FakeMachine) -> Void) {
        let fake = FakeMachine.start()
        withExtendedLifetime(fake) { body(fake) }
    }

    /// Launches the app, at `textSize` when one is given, as Settings'
    /// Larger Text sets it.
    func launch(forgetting: Bool, textSize: UIContentSizeCategory? = nil, mockup: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        terminateBeforeLaunching(app)
        app.launchEnvironment["RHO_UI_TEST"] = "1"
        app.launchArguments = forgetting ? ["-forget-machines", "YES"] : []
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize.rawValue] }
        if let mockup { app.launchArguments += ["-mockup", mockup] }
        app.launch()
        return app
    }

    func relaunch(_ app: XCUIApplication) {
        terminateBeforeLaunching(app)
        app.launchArguments = []
        app.launch()
    }

    /// A launch terminates a running instance itself, inside the same call
    /// that asks Xcode to start the next one. Keep teardown separate, and
    /// wait for XCTest to observe it, so one instance's termination never
    /// overlaps the next instance's launch. Terminate unconditionally: the
    /// state is only passively observed, so it can still be stale here.
    private func terminateBeforeLaunching(_ app: XCUIApplication) {
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: wait), "the running app terminated")
    }

    /// Opens Pair from the empty session list, pastes `pairing` into it
    /// with the paste button, as a user would, and pairs once the paste
    /// landed.
    func pair(_ app: XCUIApplication, _ pairing: String) {
        let open = app.buttons["Pair a machine"]
        XCTAssertTrue(open.waitForExistence(timeout: wait), "nothing is paired")
        open.tap()
        let field = app.textFields["Pairing code"]
        XCTAssertTrue(field.waitForExistence(timeout: wait), "the pairing sheet")
        UIPasteboard.general.string = pairing
        let paste = app.buttons["Paste"]
        XCTAssertTrue(paste.wait(for: \.isHittable, toEqual: true, timeout: wait), "the paste control")
        paste.tap()
        let pair = app.buttons["Pair"]
        XCTAssertTrue(pair.wait(for: \.isEnabled, toEqual: true, timeout: wait), "the pasted string")
        pair.tap()
    }

    /// Waits for the pairing sheet to go, if it showed: a tap while it
    /// slides away lands on nothing.
    func pairingClosed(_ app: XCUIApplication) {
        let sheet = app.navigationBars["Pair a machine"]
        XCTAssertTrue(sheet.waitForNonExistence(timeout: wait), "the pairing sheet closed")
    }

    func openSettings(_ app: XCUIApplication) {
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: wait))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: wait))
    }

    /// Opens machine `label` through Settings.
    func openMachine(_ app: XCUIApplication, _ label: String) {
        pairingClosed(app)
        openSettings(app)
        let machines = app.buttons["Machines"]
        XCTAssertTrue(machines.wait(for: \.isHittable, toEqual: true, timeout: wait), "Machines in Settings")
        machines.tap()
        let row = app.staticTexts[label]
        XCTAssertTrue(row.waitForExistence(timeout: wait), "\(label) is listed: \(app.debugDescription)")
        row.tap()
    }

    /// The open machine's status says Connected.
    func expectConnected(_ app: XCUIApplication) {
        let connected = app.staticTexts["Status, Connected"]
        XCTAssertTrue(connected.waitForExistence(timeout: wait), "connected: \(app.debugDescription)")
    }

    /// Waits for `condition`, which the fake machine answers, to hold.
    func eventually(_ what: String, _ condition: () -> Bool) {
        let deadline = Date.now.addingTimeInterval(wait)
        while !condition() {
            guard Date.now < deadline else { return XCTFail("timed out waiting: \(what)") }
            RunLoop.current.run(until: .now.addingTimeInterval(0.1))
        }
    }

    /// Launches the app, pairs it with `fake`, and opens session "first"
    /// (`s1`) once it is followed.
    func follow(_ fake: FakeMachine, textSize: UIContentSizeCategory? = nil) -> XCUIApplication {
        let app = launch(forgetting: true, textSize: textSize)
        pair(app, fake.pairing(name: "devbox"))
        openSession(app, titled: "first")
        eventually("the session is followed") { fake.followers(session: "s1") == 1 }
        return app
    }

    /// Opens the session titled `title` from the session list, opening the
    /// Settled shelf if it is there: the fake daemon's sessions have been
    /// quiet since January, so they settled on their own.
    func openSession(_ app: XCUIApplication, titled title: String) {
        pairingClosed(app)
        let settled = app.buttons["shelf-settled"]
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        eventually("\(title) or the Settled shelf is listed") { row.exists || settled.exists }
        if !row.exists {
            XCTAssertTrue(settled.wait(for: \.isHittable, toEqual: true, timeout: wait), "the Settled shelf takes a tap")
            settled.tap()
        }
        XCTAssertTrue(row.waitForExistence(timeout: wait), "\(title) is listed: \(app.debugDescription)")
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: wait), "\(title) takes a tap")
        row.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: wait), "the session opened")
    }

    /// Types `text` into `field` once it has the keyboard: focus lands a
    /// moment after the tap or the button that gives it, and `typeText`
    /// fails before then. Its keys can still be reaching the field when it
    /// returns, so wait for all of them: Send can otherwise read only their
    /// first one on a slow simulator.
    func typeText(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.wait(for: \.hasKeyboardFocus, toEqual: true, timeout: wait), "the keyboard is in \(field)")
        // An empty field's value is its placeholder.
        let value = field.value as? String ?? ""
        let before = value == field.placeholderValue ? "" : value
        field.typeText(text)
        let typed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", before + text),
            object: field
        )
        XCTAssertEqual(XCTWaiter().wait(for: [typed], timeout: wait), .completed, "the field took the whole message")
    }

    /// Keeps a screenshot of `app` as `name`, for the pull request.
    func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The composer's glass: the field and its controls.
    func composerBar(_ app: XCUIApplication) -> XCUIElement {
        let bar = app.otherElements["Composer bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: wait), "the composer")
        return bar
    }

    /// Asserts `control` settles concentric with one end of `bar`: its centre
    /// is the corner's, inset alike from that side and the bottom. On a
    /// one-line composer the bar is as tall as the end square; with an
    /// attachment strip above, the control's own square is the end.
    func assertConcentric(
        _ control: XCUIElement,
        in bar: XCUIElement,
        _ what: String,
        edge: ComposerEnd = .trailing,
        oneLine: Bool = true
    ) {
        // The composer animates as text sizes, lines or the attachment strip
        // change; XCUI can read a frame mid-animation.
        eventually("\(what): settled at the \(edge) end") {
            isConcentric(control, in: bar, edge: edge, oneLine: oneLine)
        }
        let outer = bar.frame
        let inset = switch edge {
        case .leading: control.frame.midX - outer.minX
        case .trailing: outer.maxX - control.frame.midX
        }
        XCTAssertEqual(control.frame.width, control.frame.height, accuracy: 1, "\(what): fills the end square")
        if oneLine {
            XCTAssertEqual(control.frame.height, outer.height, accuracy: 1, "\(what): fills the one-line end")
            XCTAssertEqual(inset, outer.height / 2, accuracy: 1, "\(what): one line, concentric with the \(edge) end")
            XCTAssertEqual(control.frame.midY, outer.midY, accuracy: 1, "\(what): one line, centred")
        } else {
            XCTAssertEqual(inset, control.frame.width / 2, accuracy: 1, "\(what): flush with the \(edge) edge")
            XCTAssertEqual(outer.maxY - control.frame.midY, control.frame.height / 2, accuracy: 1, "\(what): flush with the bottom")
        }
    }

    private func isConcentric(_ control: XCUIElement, in bar: XCUIElement, edge: ComposerEnd, oneLine: Bool) -> Bool {
        let outer = bar.frame
        let frame = control.frame
        let inset = switch edge {
        case .leading: frame.midX - outer.minX
        case .trailing: outer.maxX - frame.midX
        }
        guard abs(frame.width - frame.height) <= 1 else { return false }
        if oneLine {
            return abs(frame.height - outer.height) <= 1
                && abs(inset - outer.height / 2) <= 1
                && abs(frame.midY - outer.midY) <= 1
        }
        return abs(inset - frame.width / 2) <= 1
            && abs(outer.maxY - frame.midY - frame.height / 2) <= 1
    }

    /// Types `text` in the composer, once it shows.
    func compose(_ app: XCUIApplication, _ text: String) {
        let composer = app.textViews["Composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: wait), "the composer")
        composer.tap()
        typeText(text, into: composer)
    }

    /// Types `text` in the composer and sends it.
    func send(_ app: XCUIApplication, _ text: String) {
        compose(app, text)
        let send = app.buttons["Send"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: wait), "connected, it sends")
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: wait), "Send takes a tap")
        send.tap()
    }
}

extension XCUIElement {
    /// Whether the keyboard types into this element. XCUIElement answers it
    /// only by key: its public `hasFocus` is the focus engine's, on tvOS.
    var hasKeyboardFocus: Bool { value(forKey: "hasKeyboardFocus") as? Bool ?? false }
}
