import RhoMobileCore
import XCTest

/// Starting a session or a lead from the session list's "+", in the
/// ordinary app paired with a fake machine (`Harness.swift`), as rho-ui's
/// desktop starts one from its draft: the project, then the first prompt,
/// and the session opens and runs.
@MainActor
final class StartUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    /// "+", New session, a project picked from the recent ones, the first
    /// prompt typed and sent: the session opens in that project, and its
    /// first turn streams in.
    func testANewSessionStartsInAProjectAndStreams() {
        withFakeMachine { fake in
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            pairingClosed(app)
            openStart(app, "New session")
            keep(app, "new-session")

            let project = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Project'")).firstMatch
            XCTAssertTrue(project.wait(for: \.isEnabled, toEqual: true, timeout: wait), "the projects read: \(app.debugDescription)")
            project.tap()
            // The fake daemon's "first" session works in /w/a.
            let a = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'a'")).firstMatch
            XCTAssertTrue(a.waitForExistence(timeout: wait), "the recent projects: \(app.debugDescription)")
            keep(app, "projects")
            a.tap()
            XCTAssertTrue(app.navigationBars["New session"].waitForExistence(timeout: wait), "back on the sheet")

            send(app, "move")
            XCTAssertTrue(app.staticTexts["Moved."].waitForExistence(timeout: wait), "the first turn streams: \(app.debugDescription)")
            keep(app, "new-session-running")
            XCTAssertEqual(fake.cwd(session: "new-1"), "/w/a", "in the project picked")
            XCTAssertEqual(fake.prompts(session: "new-1"), 1, "one turn")
            XCTAssertEqual(fake.followers(session: "new-1"), 1, "followed once")
        }
    }

    func testBrowseReturnsToProjectsInOneBackAndChoosesTheContainingProject() {
        let app = launch(forgetting: false, mockup: "11-new-session-projects")
        let browse = app.buttons["Browse"]
        XCTAssertTrue(browse.wait(for: \.isHittable, toEqual: true, timeout: wait))
        browse.tap()
        app.buttons["Projects"].tap()
        app.buttons["~"].tap()
        app.buttons["Projects"].tap()
        app.navigationBars["Projects"].buttons.firstMatch.tap()
        XCTAssertTrue(browse.wait(for: \.isHittable, toEqual: true, timeout: wait))

        browse.tap()
        app.buttons["Projects"].tap()
        app.buttons["website"].tap()
        app.buttons["assets"].tap()
        XCTAssertTrue(app.navigationBars["assets"].waitForExistence(timeout: wait))
        let choose = app.buttons["Choose"]
        XCTAssertTrue(choose.wait(for: \.isEnabled, toEqual: true, timeout: wait))
        choose.tap()
        XCTAssertTrue(app.navigationBars["New session"].waitForExistence(timeout: wait))
        let project = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Project'")).firstMatch
        XCTAssertTrue(project.label.contains("website") || (project.value as? String) == "website")
    }

    func testBrowseOutsideHomeAddsToALeadWithoutReplacingItsPicks() {
        let app = launch(forgetting: false, mockup: "11-new-lead-projects")
        app.buttons["Browse"].tap()
        app.buttons["/Users"].tap()
        app.buttons["/"].tap()
        app.buttons["Volumes"].tap()
        app.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Browse"].waitForExistence(timeout: wait))
        app.navigationBars["Projects"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["New lead"].waitForExistence(timeout: wait))
        let projects = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Projects'")).firstMatch
        let picks = "rho-ui, rho, Volumes"
        XCTAssertTrue(projects.label.contains(picks) || (projects.value as? String) == picks)
    }

    /// "+", New lead, its first prompt sent: a lead opens, in a folder of
    /// its own, and runs.
    func testANewLeadStarts() {
        withFakeMachine { fake in
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            pairingClosed(app)
            openStart(app, "New lead")
            let projects = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Projects'")).firstMatch
            XCTAssertTrue(projects.wait(for: \.isEnabled, toEqual: true, timeout: wait), "the projects read: \(app.debugDescription)")
            keep(app, "new-lead")

            send(app, "move")
            XCTAssertTrue(app.staticTexts["Moved."].waitForExistence(timeout: wait), "the lead runs: \(app.debugDescription)")
            XCTAssertEqual(fake.agent(session: "new-1"), "lead")
            XCTAssertEqual(fake.cwd(session: "new-1"), fake.rhoHome() + "/leads/move")
        }
    }

    /// Opens the "+" menu, keeping a shot of it, and starts `kind` from it.
    private func openStart(_ app: XCUIApplication, _ kind: String) {
        let plus = app.buttons["New"]
        XCTAssertTrue(plus.wait(for: \.isEnabled, toEqual: true, timeout: wait), "connected, it starts: \(app.debugDescription)")
        plus.tap()
        let item = app.buttons[kind]
        XCTAssertTrue(item.waitForExistence(timeout: wait), "the menu: \(app.debugDescription)")
        keep(app, "menu")
        item.tap()
        XCTAssertTrue(app.navigationBars[kind].waitForExistence(timeout: wait), "the sheet: \(app.debugDescription)")
    }
}
