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

    /// With leads listed, the list shows the Leads header in full under
    /// the search field, which sits under the title, not tucked beneath it
    /// nor at the foot of the screen: right after pairing, and when the
    /// app opens again. The lead's card lists its title.
    func testTheLeadsHeaderShowsUnderTheSearchField() {
        withFakeMachine { fake in
            fake.saveSession(id: "mine", title: "Tidy my notes")
            fake.saveLead(id: "lead", title: "Coordinating the next rho-ui and rho releases")
            fake.saveLead(id: "other", title: "Ship the phone")

            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            pairingClosed(app)
            headerShowsUnderSearch(app)
            keep(app, "leads-paired")
            relaunch(app)
            headerShowsUnderSearch(app)
            keep(app, "leads-relaunched")
        }
    }

    private func headerShowsUnderSearch(_ app: XCUIApplication) {
        let header = app.buttons["leads-header"]
        XCTAssertTrue(header.waitForExistence(timeout: wait), "the Leads header: \(app.debugDescription)")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.exists, "the search field")
        let title = app.navigationBars["Sessions"]
        XCTAssertTrue(header.isHittable, "the header takes a tap")
        XCTAssertLessThan(search.frame.maxY, header.frame.midY, "the search field sits over the list: \(search.frame)")
        XCTAssertGreaterThanOrEqual(
            header.frame.minY, max(search.frame.maxY, title.frame.maxY),
            "the header lies below the search field: \(header.frame) under \(search.frame)"
        )
        let lead = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Coordinating the next rho-ui and rho releases")).firstMatch
        XCTAssertTrue(lead.exists, "the lead's title: \(app.debugDescription)")
    }

    /// A session's report to the lead that started it shows in the lead's
    /// transcript as one row, its state and the session's title, with no
    /// session id; a tap opens the report under it, as Markdown.
    func testAReportIsOneRowThatOpensTheReport() {
        withFakeMachine { fake in
            fake.saveLead(id: "lead", title: "Ship the phone")
            fake.deliverReport(session: "lead", reply: "Noted.")

            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            openSession(app, titled: "Ship the phone")
            let report = app.buttons["Done · TACO loader"]
            XCTAssertTrue(report.waitForExistence(timeout: wait), "the report's row: \(app.debugDescription)")
            XCTAssertEqual(report.value as? String, "Folded")
            let body = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'TACO loader is merged'")).firstMatch
            XCTAssertFalse(body.exists, "the report folds behind its row")
            let ids = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'w2'"))
            XCTAssertEqual(ids.count, 0, "no session id shows: \(app.debugDescription)")

            report.tap()
            XCTAssertTrue(body.waitForExistence(timeout: wait), "opened, the report shows: \(app.debugDescription)")
            XCTAssertFalse(body.label.contains("`"), "as Markdown: \(body.label)")
            keep(app, "report-open")
        }
    }
}
