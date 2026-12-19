import RhoMobileCore
import XCTest

@MainActor
final class LeadsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 180
    }

    func testPairedRelaunchWaitsForTheFirstList() {
        withFakeMachine { fake in
            fake.saveLead(id: "first", title: "First launch")
            let app = launch(forgetting: true)
            pair(app, fake.pairing(name: "devbox"))
            pairingClosed(app)
            let row = { (text: String) in
                app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            }
            XCTAssertTrue(row("First launch").waitForExistence(timeout: wait))
            app.terminate()
            fake.saveLead(id: "next", title: "Saved while away")
            fake.holdSessionLists()
            defer { fake.releaseSessionLists() }
            relaunch(app)
            eventually("the first snapshot is held") { fake.sessionListsWaiting() }
            let loading = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Loading sessions'")).firstMatch
            XCTAssertTrue(loading.waitForExistence(timeout: wait))
            XCTAssertFalse(app.staticTexts["No sessions"].exists)
            XCTAssertFalse(row("Saved while away").exists)
            fake.releaseSessionLists()
            XCTAssertTrue(row("Saved while away").waitForExistence(timeout: wait))
            XCTAssertTrue(loading.waitForNonExistence(timeout: wait))
        }
    }

    func testLeadActivityOpensTheOnlyRequester() {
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
            let activity = row("1 needs you")
            XCTAssertTrue(activity.waitForExistence(timeout: wait))
            XCTAssertTrue(activity.label.contains("0 of 2 merged"))
            XCTAssertTrue(row("Ship the phone").exists)
            XCTAssertTrue(row("Tidy my notes").exists)
            XCTAssertFalse(row("Wire the list").exists)
            XCTAssertFalse(row("Worker one").exists)
            let header = app.buttons["leads-header"]
            header.tap()
            eventually("the folded header keeps the request count") {
                header.value as? String == "Folded" && header.label.contains("1 needs you")
            }
            XCTAssertFalse(row("Ship the phone").exists)
            header.tap()
            eventually("the request is actionable again") {
                header.value as? String == "Open" && activity.exists && activity.isHittable
            }
            XCTAssertGreaterThanOrEqual(activity.frame.height, 44)
            activity.tap()
            XCTAssertTrue(app.navigationBars["Worker one"].waitForExistence(timeout: wait))
            eventually("the requester is followed") { fake.followers(session: "w1") == 1 }
        }
    }

    /// With leads listed, the list shows the Leads header in full under
    /// the search field, which sits under the title, not tucked beneath it
    /// nor at the foot of the screen: right after pairing, and when the
    /// app opens again. The lead's title is visible.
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
        let bar = app.navigationBars.firstMatch
        XCTAssertTrue(bar.buttons["Settings"].isHittable, "the home toolbar")
        XCTAssertTrue(bar.buttons["Machines"].isHittable, "direct access to Machines")
        XCTAssertTrue(header.isHittable, "the header takes a tap")
        XCTAssertLessThan(search.frame.maxY, header.frame.midY, "the search field sits over the list: \(search.frame)")
        XCTAssertGreaterThanOrEqual(
            header.frame.minY, max(search.frame.maxY, bar.frame.maxY),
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
