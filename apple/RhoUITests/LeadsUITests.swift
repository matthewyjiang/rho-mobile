import RhoMobileCore
import XCTest

/// The session list with a lead, in the ordinary app, paired with a fake
/// machine (`Harness.swift`): as on the desktop, the lead and the person's
/// own sessions list, and the sessions the lead started list in its card,
/// not on their own.
@MainActor
final class LeadsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    /// A lead started an orchestrator, which started two workers, and one
    /// of them asks the person something. The list shows the lead and the
    /// person's session; the lead's card shows the orchestrator as its
    /// workstream and the worker's question, but the workers have no rows
    /// of their own. Tapping the workstream opens it.
    func testALeadListsItsWorkstreamNotItsWorkers() {
        withFakeMachine { fake in
            fake.saveSession(id: "mine", title: "Tidy my notes")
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
            for shown in ["Ship the phone", "Tidy my notes", "Merge #12 first?", "Wire the list"] {
                XCTAssertTrue(row(shown).waitForExistence(timeout: wait), "\(shown) is listed: \(app.debugDescription)")
            }
            XCTAssertFalse(row("Worker two").exists, "a worker has no row: \(app.debugDescription)")
            let ownRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Worker one")).firstMatch
            XCTAssertFalse(ownRow.exists, "the asking worker shows under its question alone")

            row("Wire the list").tap()
            XCTAssertTrue(app.navigationBars["Wire the list"].waitForExistence(timeout: wait), "the workstream opened")
            eventually("the workstream is followed") { fake.followers(session: "orch") == 1 }
        }
    }
}
