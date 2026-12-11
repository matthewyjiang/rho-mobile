import RhoMobileCore
import XCTest

/// A subagent's session in the ordinary app paired with a fake machine
/// (`Harness.swift`): while its run writes it, the phone observes it and
/// shows the desktop's status line rather than a composer; once the run
/// ends, rho's own subagent takes a follow-up.
@MainActor
final class SubagentUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    /// The prompt "subagent" starts the fake's worker. Opened from the
    /// parent's Agents screen while it runs, its session names the worker
    /// and model and offers no Send, Steer or Stop. When the run ends, the
    /// composer returns with the desktop's follow-up hint.
    func testAnObservedSubagentShowsAStatusLineThenItsFollowUpComposer() {
        withFakeMachine { fake in
            let app = follow(fake)
            send(app, "subagent")

            let agents = app.buttons["Agents"]
            XCTAssertTrue(agents.waitForExistence(timeout: wait), "the parent offers its agents: \(app.debugDescription)")
            fake.ask(id: "sub-1", question: "Which file?")
            agents.tap()
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Read the parser'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: wait), "the subagent is listed: \(app.debugDescription)")
            row.tap()
            XCTAssertTrue(app.navigationBars["Read the parser"].waitForExistence(timeout: wait), "the subagent opened")

            XCTAssertTrue(
                app.staticTexts["worker · Huge · High"].waitForExistence(timeout: wait),
                "the agent and model it runs as: \(app.debugDescription)"
            )
            XCTAssertTrue(app.staticTexts["Message it once its run ends"].exists, "what happens once it ends")
            XCTAssertFalse(app.buttons["Send"].exists, "no Send while its run writes")
            XCTAssertFalse(app.buttons["Steer"].exists, "no Steer while its run writes")
            XCTAssertFalse(app.buttons["Stop"].exists, "no Stop while its run writes")
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "Composer bar").firstMatch.exists, "no composer")
            XCTAssertFalse(app.staticTexts["Which file?"].exists, "an observed run's question takes no answer here")

            fake.finishSubagent(parent: "s1")
            let composer = app.descendants(matching: .any).matching(identifier: "Composer").firstMatch
            XCTAssertTrue(composer.waitForExistence(timeout: wait), "the composer returns: \(app.debugDescription)")
            XCTAssertEqual(composer.label, "Message worker", "the follow-up hint")
            XCTAssertTrue(app.buttons["Send"].exists, "it takes a follow-up")
            XCTAssertFalse(app.staticTexts["Message it once its run ends"].exists, "the run's status went")
        }
    }
}
