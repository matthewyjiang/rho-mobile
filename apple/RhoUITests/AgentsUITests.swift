import RhoMobileCore
import XCTest

/// A session's agents, in the ordinary app paired with a fake machine
/// (`Harness.swift`): as the desktop's Agents tab does, an orchestrator
/// lists the workers it started, which the session list never shows, and
/// a tap opens one, so it can be watched and stopped.
@MainActor
final class AgentsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    func testSeveralRequestersOpenAgentsDirectly() {
        withFakeMachine { fake in
            fake.saveLead(id: "lead", title: "Ship the phone")
            for id in ["one", "two"] {
                fake.startSession(parent: "lead", id: id, title: "Worker \(id)", agent: "pr-worker")
                fake.ask(id: id, question: "Ready for \(id)?")
            }
            fake.deliver(session: "lead", reply: "Ready for review.")
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            pairingClosed(app)
            let activity = app.buttons.matching(NSPredicate(format: "label CONTAINS '2 need you'")).firstMatch
            XCTAssertTrue(activity.waitForExistence(timeout: wait))
            let lead = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ship the phone'")).firstMatch
            eventually("lead has an unread result") { lead.label.contains("Done") }
            activity.tap()
            XCTAssertTrue(app.navigationBars["Agents"].waitForExistence(timeout: wait))
            for id in ["one", "two"] {
                let ask = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ready for \(id)?")).firstMatch
                XCTAssertTrue(ask.waitForExistence(timeout: wait))
            }
            app.navigationBars["Agents"].buttons.element(boundBy: 0).tap()
            XCTAssertTrue(activity.waitForExistence(timeout: wait))
            eventually("leaving Agents lets the lead go") { fake.followers(session: "lead") == 0 }
            XCTAssertTrue(lead.label.contains("Done"))
            lead.tap()
            let bar = app.navigationBars["Ship the phone"]
            XCTAssertTrue(bar.waitForExistence(timeout: wait))
            bar.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(lead.waitForExistence(timeout: wait))
            eventually("opening the transcript clears Done") { !lead.label.contains("Done") }
        }
    }

    /// A lead started an orchestrator, which started two workers, and one
    /// of them asks the person something. The orchestrator, opened from
    /// the lead’s Agents screen, offers its agents: the asking worker needs you, the
    /// other is finished, folded. Opening the fold and tapping that worker
    /// opens its session, which the app then follows, the orchestrator
    /// still followed under it; going back lets the worker go.
    func testAnOrchestratorListsItsWorkers() {
        withFakeMachine { fake in
            fake.saveLead(id: "lead", title: "Ship the phone")
            fake.startSession(parent: "lead", id: "orch", title: "Wire the list", agent: "orchestrator")
            fake.startSession(parent: "orch", id: "w1", title: "Worker one", agent: "pr-worker")
            fake.startSession(parent: "orch", id: "w2", title: "Worker two", agent: "pr-worker")
            fake.ask(id: "w1", question: "Merge #12 first?")

            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            pairingClosed(app)
            let row = { (text: String) in
                app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            }
            let lead = row("Ship the phone")
            XCTAssertTrue(lead.waitForExistence(timeout: wait))
            lead.tap()
            XCTAssertTrue(app.buttons["session-agents"].waitForExistence(timeout: wait))
            app.buttons["session-agents"].tap()
            let stream = row("Wire the list")
            XCTAssertTrue(stream.waitForExistence(timeout: wait), "the workstream is listed: \(app.debugDescription)")
            stream.tap()
            XCTAssertTrue(app.navigationBars["Wire the list"].waitForExistence(timeout: wait), "the workstream opened")

            let agents = app.buttons["session-agents"]
            XCTAssertTrue(agents.waitForExistence(timeout: wait), "it offers its agents: \(app.debugDescription)")
            agents.tap()
            XCTAssertTrue(app.navigationBars["Agents"].waitForExistence(timeout: wait), "its agents opened")
            eventually("the orchestrator stays followed under its agents") { fake.followers(session: "orch") == 1 }
            XCTAssertTrue(row("Worker one").waitForExistence(timeout: wait), "the asking worker: \(app.debugDescription)")
            let finished = app.buttons["agents-finished"]
            XCTAssertTrue(finished.waitForExistence(timeout: wait), "the finished part: \(app.debugDescription)")
            XCTAssertFalse(row("Worker two").exists, "the finished part starts folded")

            finished.tap()
            let worker = row("Worker two")
            XCTAssertTrue(worker.waitForExistence(timeout: wait), "the finished worker: \(app.debugDescription)")
            worker.tap()
            XCTAssertTrue(app.navigationBars["Worker two"].waitForExistence(timeout: wait), "the worker opened")
            eventually("the worker is followed") { fake.followers(session: "w2") == 1 }
            XCTAssertEqual(fake.followers(session: "orch"), 1, "and the orchestrator under it")

            app.navigationBars["Worker two"].buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Agents"].waitForExistence(timeout: wait), "back on the agents")
            app.navigationBars["Agents"].buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Wire the list"].waitForExistence(timeout: wait), "back on the orchestrator")
            eventually("the worker, left, is let go") { fake.followers(session: "w2") == 0 }
        }
    }
}
