#if DEBUG
import Foundation
import RhoMobileCore

/// The agents the mockups show, laid out by hand as the core lays them out
/// (`Client.agents`): the Ship lead's whole tree, its Wire orchestrator's
/// workers, and the tally session's subagents, each of the session list's
/// fixtures.
extension Fixtures {
    static let shipLead = SessionKey(machine: workstation, id: "lead-ship")
    static let wireOrchestrator = SessionKey(machine: workstation, id: "o-wire")

    static func agents() -> [SessionKey: AgentsListing] {
        [shipLead: shipAgents(), wireOrchestrator: wireAgents(), tally: tallyAgents()]
    }

    private static let approvals = row(
        SessionKey(machine: workstation, id: "w-approvals"), ["rho-mobile"], "Wire approvals and questions", .needsYou, ago: 2
    )
    private static let focus = row(
        SessionKey(machine: workstation, id: "w-focus"), ["rho-mobile"], "Fix the composer's focus", .needsYou, ago: 1
    )
    private static let transcript = row(
        SessionKey(machine: workstation, id: "w-transcript"), ["rho-mobile"], "Fold a finished turn's working", .working, ago: 0
    )
    private static let icons = row(
        SessionKey(machine: workstation, id: "w-icons"), ["rho-mobile"], "Redraw the tool icons",
        mark: Mark(kind: .queued, progress: nil, state: nil, check: nil, word: "Queued · next up", under: nil), ago: 0
    )
    private static let diff = row(
        SessionKey(machine: workstation, id: "w-diff"), ["rho-mobile"], "Show a step's diff", nil, ago: 50
    )
    private static let explorer = row(
        SessionKey(machine: workstation, id: "a-explore"), ["rho-mobile"], "Find how the desktop folds a turn",
        mark: Mark(kind: .finished, progress: nil, state: nil, check: nil, word: "Done", under: nil), ago: 20
    )
    private static let probe = row(
        SessionKey(machine: workstation, id: "a-probe"), ["rho-mobile"], "Find where a step's diff comes from",
        mark: Mark(kind: .finished, progress: nil, state: nil, check: nil, word: "Done", under: nil), ago: 40
    )

    /// The Ship lead's tree, as its Agents tab lists it.
    private static func shipAgents() -> AgentsListing {
        var agents = Agents()
        agents.ask("Merge #12 before the signing PR?", by: approvals)
        agents.ask("Run `cargo test -p rho-mobile-core`?", by: focus)
        agents.end(.needsYou)
        agents.stream(
            .orchestrator,
            mark(
                .working,
                progress: "2 of 4 merged",
                check: .failing,
                under: UnderMark(kind: .needsYou, word: "2 need you")
            ),
            row(wireOrchestrator, ["rho-mobile"], "Wire the iPhone screens to the core", .working, ago: 1),
            workers: [
                (approvals, mark(.needsYou, progress: "#318", state: .open, check: .failing)),
                (focus, mark(.needsYou)),
                (transcript, mark(.working, progress: "#320", state: .open, check: .running)),
            ]
        )
        agents.stream(
            .orchestrator,
            mark(.idle, under: UnderMark(kind: .working, word: "1 working")),
            row(SessionKey(machine: workstation, id: "o-marks"), ["rho-mobile"], "Settle, snooze and pin from the phone", nil, ago: 0),
            workers: [
                (row(SessionKey(machine: workstation, id: "w-shelves"), ["rho-mobile"], "Move sessions between shelves", .working, ago: 0), mark(.working)),
                (row(SessionKey(machine: workstation, id: "w-swipe"), ["rho-mobile"], "Offer the moves on a swipe", nil, ago: 25), mark(.ciPassed, progress: "#314")),
            ]
        )
        agents.stream(
            .worker, mark(.working),
            row(SessionKey(machine: workstation, id: "w-chip"), ["rho-mobile"], "Count the back button's chip", .working, ago: 0)
        )
        agents.end(.workstreams)
        agents.agent(.delegated, row(
            SessionKey(machine: workstation, id: "a-names"), ["rho-mobile"], "Find the names UniFFI gives the agents", .working, ago: 0
        ))
        agents.end(.inProgress)
        agents.stream(
            .orchestrator, mark(.done),
            finished(row(SessionKey(machine: workstation, id: "o-pair"), ["rho-mobile"], "Pair over the bridge", nil, ago: 60 * 20)),
            workers: [(
                finished(row(SessionKey(machine: workstation, id: "w-code"), ["rho-mobile"], "Redeem a one-time code", nil, ago: 60 * 21)),
                mark(.done)
            )]
        )
        agents.stream(
            .worker, mark(.done),
            finished(row(SessionKey(machine: workstation, id: "w-icon"), ["rho-mobile"], "Draw the app icon", nil, ago: 60 * 26))
        )
        agents.agent(.delegated, explorer)
        agents.end(.finished)
        return agents.listing()
    }

    /// The Wire orchestrator's workers, and the subagent it ran.
    private static func wireAgents() -> AgentsListing {
        var agents = Agents()
        agents.agent(.started, approvals)
        agents.agent(.started, focus)
        agents.end(.needsYou)
        agents.agent(.started, transcript)
        agents.agent(.started, icons)
        agents.end(.inProgress)
        agents.agent(.started, diff)
        agents.agent(.delegated, probe)
        agents.end(.finished)
        return agents.listing()
    }

    /// The tally session's subagents, under its fold in the list.
    private static func tallyAgents() -> AgentsListing {
        var agents = Agents()
        agents.agent(.delegated, row(
            SessionKey(machine: workstation, id: "c-ties"), ["tally"], "Measure how often words tie", .working, ago: 0
        ))
        agents.end(.inProgress)
        agents.agent(.delegated, row(
            SessionKey(machine: workstation, id: "c-sort"), ["tally"], "Bisect the old sort",
            mark: Mark(kind: .finished, progress: nil, state: nil, check: nil, word: "Done", under: nil), ago: 12
        ))
        agents.end(.finished)
        return agents.listing()
    }

    /// `row`, marked Done by rho or the person: its workstream is muted.
    private static func finished(_ row: ListRow) -> ListRow {
        var row = row
        row.finished = true
        return row
    }
}

/// A session's agents as the core builds them: rows, once each, and parts
/// of lines that point at them, each part ended in turn.
private struct Agents {
    var rows: [ListRow] = []
    var parts: [AgentsPart] = []
    /// The lines of the part not yet ended.
    var lines: [AgentLine] = []

    /// `row`'s index, added if new.
    mutating func place(_ row: ListRow) -> UInt32 {
        if let known = rows.firstIndex(where: { $0.key == row.key }) { return UInt32(known) }
        rows.append(row)
        return UInt32(rows.count - 1)
    }

    mutating func ask(_ question: String, by asker: ListRow) {
        let index = place(asker)
        let input = UInt64(lines.count + 1)
        lines.append(AgentLine(
            id: "ask-\(asker.machine)/\(asker.id)-\(input)", item: .ask(row: index, input: input, question: question)
        ))
    }

    mutating func stream(_ kind: StreamKind, _ mark: Mark, _ row: ListRow, workers: [(ListRow, Mark)] = []) {
        let index = place(row)
        lines.append(AgentLine(id: "stream-\(row.machine)/\(row.id)", item: .stream(row: index, kind: kind, mark: mark)))
        for (worker, mark) in workers {
            let index = place(worker)
            lines.append(AgentLine(id: "worker-\(worker.machine)/\(worker.id)", item: .worker(row: index, mark: mark)))
        }
    }

    mutating func agent(_ role: ChildRole, _ row: ListRow) {
        let index = place(row)
        lines.append(AgentLine(id: "agent-\(row.machine)/\(row.id)", item: .agent(row: index, role: role)))
    }

    /// Ends `part` with the lines since the last, counting them as the
    /// core does: workers aside.
    mutating func end(_ part: AgentPart) {
        let title = switch part {
        case .needsYou: "Needs you"
        case .workstreams: "Workstreams"
        case .inProgress: "In progress"
        case .finished: "Finished"
        }
        let count = lines.count { if case .worker = $0.item { false } else { true } }
        parts.append(AgentsPart(part: part, title: title, count: UInt32(count), lines: lines))
        lines = []
    }

    /// The listing, counting what the session started and runs, as the
    /// core does: its workstreams and agents.
    func listing() -> AgentsListing {
        let count = parts.flatMap(\.lines).count {
            switch $0.item {
            case .stream, .agent: true
            case .ask, .worker: false
            }
        }
        return AgentsListing(count: UInt32(count), parts: parts, rows: rows)
    }
}
#endif
