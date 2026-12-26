#if DEBUG
import Foundation
import RhoMobileCore

/// The session lists the mockups show, laid out by hand as the core lays
/// one out (rho-ui-core's `SessionList`): two lead summaries, the
/// person's own sessions ranked as an inbox, pinned first, then the
/// shelves.
extension Fixtures {
    /// How the list stands in a state.
    struct ListShape {
        var leadsFolded = false
        var releaseDone = false
        var shelvesOpen = false
        /// A quiet day: no leads, and one session active, so the shelves
        /// come up first.
        var quiet = false
        /// The machine the list is kept to.
        var only: String?
    }

    static func list(_ shape: ListShape = ListShape()) -> SessionListing {
        var list = Listing(only: shape.only)
        let ship = shipLead
        let release = SessionKey(machine: devbox, id: "lead-release")
        let leads = shape.quiet ? [] : [ship, release].filter { shape.only == nil || $0.machine == shape.only }
        if !leads.isEmpty {
            list.section("leads", .leads(
                count: UInt32(leads.count), waiting: leads.contains(ship) ? 1 : 0, done: shape.releaseDone && leads.contains(release) ? 1 : 0,
                fold: shape.leadsFolded ? .closed : .open,
                toggle: .leads
            ))
        }
        if !shape.leadsFolded && !leads.isEmpty {
            if leads.contains(ship), let tree = agents()[ship] {
                for member in tree.rows { _ = list.place(member) }
                list.lead(row(ship, ["rho-mobile", "rho-ui", "rho"], "Make approvals and questions work across paired machines on iPhone", .working, ago: 3),
                          activity: InboxActivity(waiting: 2, onlyRequest: nil, lost: 0, failing: 0, working: 2, done: 0, merged: 1, total: 4))
            }
            if leads.contains(release) {
                list.lead(row(release, ["rho", "rho-ui"], "Coordinating the next rho-ui and rho releases", .working, ago: 0),
                          activity: InboxActivity(waiting: 0, onlyRequest: nil, lost: 0, failing: 0, working: 3, done: 0, merged: 5, total: 8))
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
        list.session(row(tally, ["tally"], "Sort tally ties alphabetically and add a test", .working, ago: 0))
        list.session(row(SessionKey(machine: workstation, id: "s-list"), ["rho-ui"], "Move the session list model into rho-ui-core", .working, ago: 2))
        list.session(row(SessionKey(machine: devbox, id: "s-dot"), ["dotfiles"], "Add git branch to tmux status bar", nil, ago: 48))
    }

    /// The core's word for each mark, as rho-ui-core's `Status::word` and
    /// `Phase::word` say them.
    static func mark(
        _ kind: MarkKind,
        progress: String? = nil,
        state: MarkKind? = nil,
        check: Check? = nil,
        under: UnderMark? = nil
    ) -> Mark {
        let word = switch kind {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .done: "Done"
        case .watching: "Watching"
        case .failed: "Failed"
        case .ciFailing: "CI failing"
        case .ciRunning: "CI running"
        case .ciPassed: "CI passed"
        case .idle: ""
        default: "\(kind)"
        }
        return Mark(kind: kind, progress: progress, state: state, check: check, word: word, under: under)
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
        row(key, projects, title, mark: status.map { mark($0) }, ago: minutes, pinned: pinned, wakes: wakes)
    }

    static func row(
        _ key: SessionKey, _ projects: [String], _ title: String, mark status: Mark?,
        ago minutes: Int64, pinned: Bool = false, wakes: Int64? = nil, bot: ListBotKind? = nil
    ) -> ListRow {
        ListRow(
            machine: key.machine, id: key.id, title: title, plainTitle: title, projects: projects,
            projectNames: projectNames(projects), status: status, pinned: pinned, wakes: wakes, away: false, heardOnly: false, finished: false, updated: t - minutes * 60,
            moves: [], heard: nil, origin: nil, bot: bot
        )
    }

    /// The moves `row` offers on `shelf`, near enough to the core's rule
    /// for the mockups: at the top of its family or under a starter.
    static func moves(of row: ListRow, top: Bool, shelf: Part) -> [SessionMove] {
        let busy: Set<MarkKind> = [.working, .needsYou, .asking, .waiting, .queued]
        let pin: [SessionMove] = top ? [row.pinned ? .unpin : .pin] : []
        if row.pinned || row.status.map({ busy.contains($0.kind) }) == true { return pin }
        let snoozes: [SessionMove] = [.snooze(snooze: .hour), .snooze(snooze: .fourHours), .snooze(snooze: .day)]
        let shelved: [SessionMove] = switch (top, shelf) {
        case (false, .active), (false, .working): [.settle]
        case (false, _): []
        case (true, .active), (true, .working): snoozes + [.settle]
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

    var listing: SessionListing { SessionListing(sections: sections, rows: rows) }

    /// A row the list holds, by index, with the key its lines' IDs use.
    struct Placed {
        let index: UInt32
        let row: ListRow
        var key: String { "\(row.machine)/\(row.id)" }
    }

    /// `row`'s index, added with the moves it offers if new: at the top
    /// of its family or under a starter, on `shelf`.
    mutating func place(_ row: ListRow, top: Bool = false, shelf: Part = .active) -> Placed {
        if let known = rows.firstIndex(where: { $0.key == row.key }) { return Placed(index: UInt32(known), row: row) }
        var row = row
        row.moves = Fixtures.moves(of: row, top: top, shelf: shelf)
        rows.append(row)
        return Placed(index: UInt32(rows.count - 1), row: row)
    }

    func shows(_ row: ListRow) -> Bool { only == nil || row.machine == only }

    mutating func section(_ id: String, _ header: SectionHeader? = nil) {
        sections.append(ListSection(id: id, header: header, lines: []))
    }

    mutating func line(_ id: String, _ item: ListItem) {
        if sections.isEmpty { section("sessions") }
        sections[sections.count - 1].lines.append(ListLine(id: id, item: item))
    }

    mutating func lead(_ row: ListRow, activity: InboxActivity) {
        let placed = place(row, top: true)
        line("lead-\(placed.key)", .lead(row: placed.index, activity: activity))
    }

    mutating func session(_ row: ListRow, channels: [ListRow] = []) {
        guard shows(row) else { return }
        let placed = place(row, top: true)
        let channelIndices = channels.map { place($0, top: false).index }
        line("session-\(placed.key)", .session(row: placed.index, activity: nil, channels: channelIndices))
    }

    mutating func shelf(_ shelf: Part, _ shelved: [ListRow], count: UInt32, open isOpen: Bool, more: UInt32 = 0) {
        let shown = shelved.filter { shows($0) }
        guard !shown.isEmpty else { return }
        let label = switch shelf {
        case .active: "Active"
        case .working: "Working"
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
            line("shelved-\(placed.key)", .shelved(row: placed.index))
        }
        if more > 0 { line("more-\(name)", .more(count: more, toggle: .more(shelf: shelf))) }
    }
}
#endif
