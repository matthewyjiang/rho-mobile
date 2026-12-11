#if DEBUG
import Foundation
import RhoMobileCore

/// The session lists the mockups show, laid out by hand as the core lays
/// one out (rho-ui-core's `SessionList`): two leads over their cards, the
/// person's own sessions ranked as an inbox, pinned first, then the
/// shelves.
extension Fixtures {
    /// How the list stands in a state.
    struct ListShape {
        var leadsFolded = false
        var shelvesOpen = false
        /// A quiet day: no leads, and one session active, so the shelves
        /// come up first.
        var quiet = false
        /// The machine the list is kept to.
        var only: String?
    }

    static func list(_ shape: ListShape = ListShape()) -> SessionListing {
        var list = Listing(only: shape.only)
        let ship = SessionKey(machine: workstation, id: "lead-ship")
        let release = SessionKey(machine: devbox, id: "lead-release")
        let leads = shape.quiet ? [] : [ship, release].filter { shape.only == nil || $0.machine == shape.only }
        if !leads.isEmpty {
            list.section("leads", .leads(
                count: UInt32(leads.count), waiting: leads.contains(ship) ? 1 : 0, done: 0, fold: shape.leadsFolded ? .closed : .open,
                toggle: .leads
            ))
        }
        if !shape.leadsFolded && !leads.isEmpty {
            list.card(row(ship, ["rho-mobile", "rho-ui", "rho"], "Ship rho-mobile M6", .needsYou, ago: 3)) { card, lead in
                card.ask(
                    "Merge #12 before the signing PR?",
                    by: row(SessionKey(machine: workstation, id: "w-approvals"), ["rho-mobile"], "Wire approvals and questions", .needsYou, ago: 2)
                )
                card.ask(
                    "Run `cargo test -p rho-mobile-core`?",
                    by: row(SessionKey(machine: workstation, id: "w-focus"), ["rho-mobile"], "Fix the composer's focus", .needsYou, ago: 1)
                )
                card.stream(.orchestrator, mark(.needsYou), row(SessionKey(machine: workstation, id: "o-wire"), ["rho-mobile"], "Wire the iPhone screens to the core", .working, ago: 1))
                card.stream(.orchestrator, Mark(kind: .working, progress: "1 of 2 merged", word: "Working"), row(SessionKey(machine: workstation, id: "o-marks"), ["rho-mobile"], "Settle, snooze and pin from the phone", .working, ago: 0))
                card.stream(.worker, mark(.working), row(SessionKey(machine: workstation, id: "w-chip"), ["rho-mobile"], "Count the back button's chip", .working, ago: 0))
                card.line("done-\(lead.key)", .leadDone(count: 2, fold: .closed, toggle: .settled(machine: lead.row.machine, session: lead.row.id)))
            }
            list.card(row(release, ["rho", "rho-ui"], "Coordinating the next rho-ui and rho releases", .working, ago: 0)) { card, _ in
                card.stream(.orchestrator, mark(.idle), row(SessionKey(machine: devbox, id: "o-notes"), ["rho"], "Write the release notes", nil, ago: 40))
                card.stream(.worker, Mark(kind: .queued, progress: nil, word: "Queued · next up"), row(SessionKey(machine: devbox, id: "w-bump"), ["rho"], "Bump the protocol version", mark: Mark(kind: .queued, progress: nil, word: "Queued · next up"), ago: 5))
            }
        }
        if !leads.isEmpty { list.section("sessions", .sessions) }
        list.session(row(SessionKey(machine: workstation, id: "s-mobile"), ["rho-mobile"], "Mock the iPhone screens", nil, ago: 130, pinned: true))
        if !shape.quiet { active(&list) }

        let snoozed = [
            row(SessionKey(machine: workstation, id: "z-icons"), ["rho-ui"], "Redraw the tool icons", nil, ago: 60 * 5, wakes: t + 3 * 3600),
            row(SessionKey(machine: devbox, id: "z-backup"), ["dotfiles"], "Back up the old configs", nil, ago: 60 * 30, wakes: t + 26 * 3600),
        ]
        list.shelf(.snoozed, snoozed, count: 2, open: shape.shelvesOpen)
        let settled = settledTitles.enumerated().map { n, title in
            row(SessionKey(machine: n.isMultiple(of: 3) ? devbox : workstation, id: "x-\(n)"), [settledProjects[n % settledProjects.count]], title, nil, ago: Int64(60 * 24 * (8 + n)))
        }
        list.shelf(.settled, settled, count: 41, open: shape.shelvesOpen, more: 16)
        return list.listing
    }

    /// The active sessions but the pinned one, ranked as an inbox.
    private static func active(_ list: inout Listing) {
        list.session(row(flaky, ["rho-ui"], "Fix the flaky reconnect test", .needsYou, ago: 1))
        list.session(row(blog, ["blog"], "Add estimated reading time to post titles", .needsYou, ago: 4))
        list.session(row(tool, ["tool"], "Set up the new tool", .needsYou, ago: 6))
        list.session(row(SessionKey(machine: workstation, id: "s-csv"), ["csvpeek"], "Add --columns option to csvpeek", .done, ago: 34))
        list.session(row(SessionKey(machine: devbox, id: "s-waitfor"), ["waitfor"], "Clarify and simplify parse_duration parsing", mark: mark(.watching), ago: 33))
        list.session(row(tally, ["tally"], "Sort tally ties alphabetically and add a test", .working, ago: 0)) { list, starter in
            list.line("fold-\(starter.key)", .fold(agents: 2, waiting: 0, done: 0, working: 1, fold: .open, toggle: starter.fold))
            list.child(row(SessionKey(machine: workstation, id: "c-ties"), ["tally"], "Measure how often words tie", .working, ago: 0))
            list.child(row(SessionKey(machine: workstation, id: "c-sort"), ["tally"], "Bisect the old sort", mark: Mark(kind: .finished, progress: nil, word: "Done"), ago: 12))
        }
        list.session(row(SessionKey(machine: workstation, id: "s-list"), ["rho-ui"], "Move the session list model into rho-ui-core", .working, ago: 2))
        list.session(row(SessionKey(machine: devbox, id: "s-dot"), ["dotfiles"], "Add git branch to tmux status bar", nil, ago: 48)) { list, starter in
            list.line("fold-\(starter.key)", .fold(agents: 1, waiting: 0, done: 0, working: 0, fold: .closed, toggle: starter.fold))
        }

    }

    /// The core's word for each mark, as rho-ui-core's `Status::word` and
    /// `Phase::word` say them.
    static func mark(_ kind: MarkKind) -> Mark {
        let word = switch kind {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .done: "Done"
        case .watching: "Watching"
        case .idle: "Idle"
        default: "\(kind)"
        }
        return Mark(kind: kind, progress: nil, word: word)
    }

    /// The projects in words, as the core's `project_names` says them.
    static func projectNames(_ projects: [String]) -> String {
        switch projects.count {
        case 0, 1: projects.first ?? ""
        case 2: projects.joined(separator: " + ")
        default: "\(projects[0]) + \(projects.count - 1) more"
        }
    }

    static func row(
        _ key: SessionKey, _ projects: [String], _ title: String, _ status: MarkKind?,
        ago minutes: Int64, pinned: Bool = false, wakes: Int64? = nil
    ) -> ListRow {
        row(key, projects, title, mark: status.map(mark), ago: minutes, pinned: pinned, wakes: wakes)
    }

    static func row(
        _ key: SessionKey, _ projects: [String], _ title: String, mark status: Mark?,
        ago minutes: Int64, pinned: Bool = false, wakes: Int64? = nil
    ) -> ListRow {
        ListRow(
            machine: key.machine, id: key.id, title: title, plainTitle: title, projects: projects,
            projectNames: projectNames(projects), status: status, pinned: pinned, wakes: wakes, away: false, heardOnly: false, finished: false, updated: t - minutes * 60,
            moves: [], heard: nil, origin: nil
        )
    }

    /// The moves `row` offers on `shelf`, near enough to the core's rule
    /// for the mockups: at the top of its family or under a starter.
    static func moves(of row: ListRow, top: Bool, shelf: Shelf) -> [SessionMove] {
        let busy: Set<MarkKind> = [.working, .needsYou, .asking, .waiting, .queued]
        let pin: [SessionMove] = top ? [row.pinned ? .unpin : .pin] : []
        if row.pinned || row.status.map({ busy.contains($0.kind) }) == true { return pin }
        let snoozes: [SessionMove] = [.snooze(snooze: .hour), .snooze(snooze: .fourHours), .snooze(snooze: .day)]
        let shelved: [SessionMove] = switch (top, shelf) {
        case (false, .active): [.settle]
        case (false, _): []
        case (true, .active): snoozes + [.settle]
        case (true, .snoozed): [.restore, .settle]
        case (true, .settled): [.restore]
        }
        return pin + shelved
    }

    private static let settledTitles = [
        "Trim the README's install section", "Add a --dry-run flag to the sync", "Port the theme to OkLCH",
        "Find why the build cache misses", "Rename the pairing strings", "Draw the app icon", "Pin the toolchain",
        "Fix the fold chevron's size", "Write the bridge's threat model", "Measure the job list's cost",
        "Teach the tally CLI to read stdin", "Move the keychain calls off the main thread", "Profile the transcript",
        "Answer the review on #40", "Rebase the old FFI branch", "Split the client's tests", "Retire the mockup step",
        "Sort the machines by label", "Check the Simulator's socket path", "Cut a TestFlight build",
        "Fix the age column's width", "Ask about the push entitlement", "Read the UniFFI 0.30 notes",
        "Tidy the contact sheet script", "Bump tokio",
    ]
    private static let settledProjects = ["rho-ui", "rho-mobile", "tally", "dotfiles", "rho"]
}

/// A listing as the core builds one: rows, once each, and sections of
/// lines that point at them, kept to one machine as the core's filter
/// keeps it.
private struct Listing {
    let only: String?
    var rows: [ListRow] = []
    var sections: [ListSection] = []
    /// Whether the last section takes the next line: not after a card.
    var open = false

    var listing: SessionListing { SessionListing(sections: sections, rows: rows) }

    /// A row the list holds, by index, with the key its lines' IDs use.
    struct Placed {
        let index: UInt32
        let row: ListRow
        var key: String { "\(row.machine)/\(row.id)" }

        /// Its fold's toggle.
        var fold: ListToggle { .fold(machine: row.machine, session: row.id) }
    }

    /// `row`'s index, added with the moves it offers if new: at the top
    /// of its family or under a starter, on `shelf`.
    mutating func place(_ row: ListRow, top: Bool = false, shelf: Shelf = .active) -> Placed {
        if let known = rows.firstIndex(where: { $0.key == row.key }) { return Placed(index: UInt32(known), row: row) }
        var row = row
        row.moves = Fixtures.moves(of: row, top: top, shelf: shelf)
        rows.append(row)
        return Placed(index: UInt32(rows.count - 1), row: row)
    }

    func shows(_ row: ListRow) -> Bool { only == nil || row.machine == only }

    mutating func section(_ id: String, _ header: SectionHeader? = nil) {
        sections.append(ListSection(id: id, header: header, lines: []))
        open = true
    }

    mutating func line(_ id: String, _ item: ListItem) {
        if !open { section("sessions") }
        sections[sections.count - 1].lines.append(ListLine(id: id, item: item))
    }

    /// A lead's card, the first under the leads' header: its row, and what
    /// `body` puts under it.
    mutating func card(_ lead: ListRow, _ body: (inout Listing, Placed) -> Void) {
        guard shows(lead) else { return }
        let placed = place(lead, top: true)
        let id = "lead-\(placed.key)"
        if !(open && sections.last.map { $0.id == "leads" && $0.lines.isEmpty } == true) { section(id) }
        line(id, .lead(row: placed.index))
        body(&self, placed)
        open = false
    }

    mutating func ask(_ question: String, by asker: ListRow) {
        let placed = place(asker)
        let input = UInt64(rows.count)
        line("ask-\(placed.key)-\(input)", .ask(row: placed.index, input: input, question: question))
    }

    mutating func stream(_ kind: StreamKind, _ mark: Mark, _ row: ListRow) {
        let placed = place(row)
        line("stream-\(placed.key)", .stream(row: placed.index, kind: kind, mark: mark))
    }

    mutating func session(_ row: ListRow, _ under: (inout Listing, Placed) -> Void = { _, _ in }) {
        guard shows(row) else { return }
        let placed = place(row, top: true)
        line("session-\(placed.key)", .session(row: placed.index))
        under(&self, placed)
    }

    mutating func child(_ row: ListRow) {
        let placed = place(row)
        line("child-\(placed.key)", .child(row: placed.index))
    }

    mutating func shelf(_ shelf: Shelf, _ shelved: [ListRow], count: UInt32, open isOpen: Bool, more: UInt32 = 0) {
        let shown = shelved.filter { shows($0) }
        guard !shown.isEmpty else { return }
        let label = switch shelf {
        case .active: "Active"
        case .snoozed: "Snoozed"
        case .settled: "Settled"
        }
        let name = label.lowercased()
        section("shelf-\(name)", .shelf(
            shelf: shelf, label: label, count: only == nil ? count : UInt32(shown.count), fold: isOpen ? .open : .closed,
            toggle: .shelf(shelf: shelf)
        ))
        guard isOpen else { return }
        for row in shown {
            let placed = place(row, top: true, shelf: shelf)
            line("shelved-\(placed.key)", .shelved(row: placed.index, nested: false))
        }
        if more > 0 { line("more-\(name)", .more(count: more, toggle: .more(shelf: shelf))) }
    }
}
#endif
