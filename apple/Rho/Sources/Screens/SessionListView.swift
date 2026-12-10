import RhoMobileCore
import SwiftUI

/// Every machine's sessions, as rho-ui's sidebar lays them out
/// (rho-ui-core's `SessionList`, through `ClientEvent.sessionsChanged`):
/// the leads first, each a card of its own with the requests under it
/// that wait on the person and its workstreams; then the person's own
/// sessions, with those each started under its fold; then the Snoozed and
/// Settled shelves, folded. The machine filter and the search narrow it in
/// the core.
struct SessionListView: View {
    @Environment(Store.self) private var store

    @State private var query = ""
    /// The machine the filter narrows the list to.
    @State var filter: String?
    /// The pairing sheet, while it shows.
    @State var pairing: PairView.Start?
    /// The sheet starting a session or a lead, while it shows.
    @State var starting: StartView.Setup?
    /// Opens a screen on the stack, as the session a start started.
    var open: (Route) -> Void = { _ in }
    @ScaledLayout private var layout

    var body: some View {
        Group {
            if store.machines.isEmpty {
                PairFirst(pairing: $pairing)
            } else {
                list
                    .overlay { empty }
            }
        }
        // Under the title, not floating over the list's last rows. On the
        // screen from the start, even with nothing to search: added once the
        // first machine paired, it went to the foot of the screen instead.
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
        .navigationTitle("Sessions")
        .toolbarTitleDisplayMode(.inlineLarge)
        .onChange(of: query, initial: true) { store.search(query) }
        .onChange(of: filter, initial: true) { store.filter(machine: filter) }
        // The filter is the list's to keep: a machine removed lets it go.
        .onChange(of: store.machines.map(\.id)) { _, ids in
            if let filter, !ids.contains(filter) { self.filter = nil }
        }
        .toolbar { toolbar }
        .sheet(item: $pairing) { PairView(start: $0) }
        .startSheet($starting) { open(.session($0)) }
    }

    /// The machines this list draws from.
    private var listed: [MachineSummary] {
        store.machines.filter { m in filter.map { m.id == $0 } ?? true }
    }

    /// Why some of the list may not be as the machines have it, by machine:
    /// one that isn't connected, or whose list didn't read, which keeps the
    /// sessions it read last.
    private var problems: [(machine: String, line: MachineStateLine)] {
        listed.compactMap { machine in
            if !machine.state.isConnected { return (machine.id, MachineStateLine(machine: machine)) }
            return store.staleLists[machine.id].map {
                (machine.id, MachineStateLine(label: machine.label, line: "Can't refresh: \($0)", failed: true))
            }
        }
    }

    private var list: some View {
        List {
            let problems = problems
            if !problems.isEmpty {
                Section {
                    ForEach(problems, id: \.machine) { $0.line }
                }
            }
            // One listing for every line, so each finds its row in it.
            let listing = store.list
            ForEach(listing.sections, id: \.id) { section in
                Section {
                    ForEach(section.lines, id: \.id) { line($0.item, in: listing) }
                } header: {
                    if let header = section.header { self.header(header, of: section.id) }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: Headers

    /// Section `id`'s header.
    @ViewBuilder private func header(_ header: SectionHeader, of id: String) -> some View {
        switch header {
        case let .leads(count, waiting, done, fold, toggle):
            FoldHeader(fold: fold, count: count, toggle: { store.toggle(toggle) }) {
                Text("Leads")
                // Folded, it says what waits under it, as a fold line does.
                if fold == .closed {
                    Tally(waiting: waiting, done: done)
                }
            }
            .accessibilityIdentifier("leads-header")
        case .sessions:
            Text("Sessions")
        case let .shelf(shelf, label, count, fold, toggle):
            FoldHeader(fold: fold, count: count, toggle: { store.toggle(toggle) }) {
                Label(label, systemImage: shelf.symbol)
            }
            .accessibilityIdentifier(id)
        }
    }

    // MARK: Lines

    @ViewBuilder private func line(_ item: ListItem, in listing: SessionListing) -> some View {
        switch item {
        case let .lead(ix), let .session(ix):
            let row = listing.row(ix)
            rowLink(row) {
                SessionRowView(row: row, machine: machineLabel(row), clock: store.clock)
            }
            .sessionMoves(row)
        case let .ask(ix, _, question):
            let row = listing.row(ix)
            rowLink(row) {
                AskRowView(question: question, asker: row)
            }
        case let .stream(ix, kind, mark):
            let row = listing.row(ix)
            rowLink(row) {
                StreamRowView(row: row, kind: kind, mark: mark)
            }
            .sessionMoves(row)
        case let .leadDone(count, fold, toggle):
            FoldLine(fold: fold, toggle: { store.toggle(toggle) }) {
                Text("\(count) done")
            }
        case let .fold(agents, waiting, done, working, fold, toggle):
            FoldLine(fold: fold, toggle: { store.toggle(toggle) }) {
                Text(agents == 1 ? "1 agent" : "\(agents) agents")
                Tally(waiting: waiting, done: done, working: working)
            }
        case let .settled(count, fold, toggle):
            FoldLine(fold: fold, toggle: { store.toggle(toggle) }) {
                Text("\(count) settled")
            }
        case let .child(ix):
            let row = listing.row(ix)
            rowLink(row) {
                LineRowView(row: row, clock: store.clock, muted: row.away)
                    .padding(.leading, layout[Row.nestedIndent])
            }
            .sessionMoves(row)
        case let .shelved(ix, nested):
            let row = listing.row(ix)
            rowLink(row) {
                LineRowView(row: row, clock: store.clock, muted: false)
                    .padding(.leading, nested ? layout[Row.nestedIndent] : Space.joined.points)
            }
            .sessionMoves(row)
        case let .more(count, toggle):
            Button("Show \(count) more") { store.toggle(toggle) }
                .frame(minHeight: Control.hitArea.points)
        }
    }

    /// `row`'s content, opening its session unless only a machine the app
    /// doesn't reach lists it, as rho-ui's sidebar gives such a row no click.
    @ViewBuilder private func rowLink<Content: View>(_ row: ListRow, @ViewBuilder content: () -> Content) -> some View {
        if row.heardOnly {
            content()
        } else {
            NavigationLink(value: Route.session(row.key)) {
                content()
            }
        }
    }

    /// A row names its machine only while the list spans several.
    private func machineLabel(_ row: ListRow) -> String? {
        guard filter == nil, store.machines.count > 1 else { return nil }
        return store.machine(row.machine)?.label
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if store.machines.count > 1 {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Machine", selection: $filter) {
                        Text("All machines").tag(String?.none)
                        ForEach(store.machines) { m in
                            Text(m.label).tag(Optional(m.id))
                        }
                    }
                } label: {
                    Label("Machine", systemImage: filter == nil
                        ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink(value: Route.machines) {
                Label("Machines", systemImage: "desktopcomputer")
            }
        }
        if !store.machines.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                // On the machine the list keeps to, else the first connected.
                let connected = store.machines.filter(\.state.isConnected).map(\.id)
                StartMenu { kind in
                    let kept = filter.flatMap { connected.contains($0) ? $0 : nil }
                    starting = StartView.Setup(kind: kind, machine: kept ?? connected.first)
                }
                .disabled(connected.isEmpty)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if store.list.sections.isEmpty && !query.isEmpty {
            ContentUnavailableView.search(text: query)
        } else if store.list.sections.isEmpty && problems.isEmpty {
            ContentUnavailableView("No sessions", systemImage: "bubble.left.and.bubble.right")
        }
    }
}

/// One line saying why a machine or a session doesn't follow along, as a
/// machine that isn't connected: the list's and a session's offline state.
struct MachineStateLine: View {
    /// What it is about, such as the machine.
    let label: String
    /// What is wrong, after it.
    var line: String?
    /// Whether it stays so until something changes, rather than being on
    /// its way back: a warning rather than a spinner.
    let failed: Bool
    @ScaledLayout private var layout

    var body: some View {
        HStack(spacing: layout[Row.glyphText]) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.rhoDanger)
            } else {
                ProgressView()
            }
            Text("\(Text(label).fontWeight(.medium))  \(Text(line ?? "").foregroundStyle(.secondary))")
        }
        .font(.subheadline)
        .frame(minHeight: Control.hitArea.points)
    }
}

extension MachineStateLine {
    init(machine: MachineSummary) {
        self.init(label: machine.label, line: machine.state.line, failed: machine.state.isFailed)
    }
}

extension SessionListing {
    /// The row an item points at.
    func row(_ index: UInt32) -> ListRow { rows[Int(index)] }
}

extension SessionListing {
    /// A list of nothing.
    static let empty = SessionListing(sections: [], rows: [])
}
