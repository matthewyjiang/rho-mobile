import RhoMobileCore
import SwiftUI

/// The shared inbox, filtered and ranked by rho-ui-core.
struct SessionListView: View {
    @Environment(Store.self) private var store

    @State private var query = ""
    @State private var expandedBots: Set<SessionKey> = []
    /// The machine the filter narrows the list to.
    @State var filter: String?
    /// The pairing sheet, while it shows.
    @State var pairing: PairView.Start?
    /// The sheet starting a session or a lead, while it shows.
    @State var starting: StartView.Setup?
    /// Opens a screen on the stack, as the session a start started.
    var open: (Route) -> Void = { _ in }

    var body: some View {
        Group {
            if store.machines.isEmpty {
                PairFirst(pairing: $pairing)
            } else {
                VStack(spacing: Space.joined.points) {
                    InboxSearch(query: $query)
                        .fixedSize(horizontal: false, vertical: true)
                    if let filter, let machine = store.machine(filter) {
                        Button { self.filter = nil } label: {
                            HStack {
                                Image(systemName: "desktopcomputer")
                                Text(machine.label)
                                Spacer()
                                Image(systemName: "xmark.circle.fill")
                            }
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: Control.hitArea.points)
                            .contentShape(.rect)
                        }
                        .accessibilityLabel("Clear machine filter: \(machine.label)")
                        .padding(.horizontal)
                    }
                    list.overlay { empty }.scrollDismissesKeyboard(.immediately)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: query, initial: true) { store.search(query) }
        .onChange(of: filter, initial: true) { store.filter(machine: filter) }
        // The filter is the list's to keep: a machine removed lets it go.
        .onChange(of: store.machines.map(\.id)) { _, ids in
            if ids.isEmpty { query = "" }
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
            switch store.listStates[machine.id] {
            case .current: return nil
            case let .stale(message):
                return (machine.id, MachineStateLine(label: machine.label, line: "Can't refresh: \(message)", failed: true))
            case nil:
                return (machine.id, MachineStateLine(label: machine.label, line: "Loading sessions", failed: false))
            }
        }
    }

    private var list: some View {
        List {
            let problems = problems
            if !problems.isEmpty {
                Section {
                    ForEach(problems, id: \.machine) { problem in
                        NavigationLink(value: Route.machine(problem.machine)) {
                            problem.line.fixedSize(horizontal: false, vertical: true)
                        }
                        .listRowSeparator(.hidden)
                    }
                }
            }
            // One listing for every line, so each finds its row in it.
            let listing = store.list
            ForEach(listing.sections, id: \.id) { section in
                Section {
                    ForEach(section.lines, id: \.id) { entry in
                        line(entry.item, in: listing)
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    }
                } header: {
                    if let header = section.header {
                        self.header(header, of: section.id)
                            .font(.title3.bold())
                            .foregroundStyle(.primary)
                            .textCase(nil)
                            .lineLimit(nil)
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    // MARK: Headers

    /// Section `id`'s header.
    @ViewBuilder private func header(_ header: SectionHeader, of id: String) -> some View {
        switch header {
        case let .leads(count, waiting, done, fold, toggle):
            InboxHeader(fold: fold, count: count, waiting: waiting, done: done, toggle: { store.toggle(toggle) }) {
                Text("Leads")
            }
            .accessibilityIdentifier("leads-header")
        case .sessions:
            Text("Sessions")
        case let .shelf(shelf, label, count, fold, toggle):
            InboxHeader(fold: fold, count: count, toggle: { store.toggle(toggle) }) {
                Label(label, systemImage: shelf.symbol)
            }
            .accessibilityIdentifier(id)
        }
    }

    // MARK: Lines

    @ViewBuilder private func line(_ item: ListItem, in listing: SessionListing) -> some View {
        switch item {
        case let .lead(ix, activity):
            inboxRow(listing.row(ix), activity: activity, channels: [], in: listing)
        case let .session(ix, activity, channels):
            inboxRow(listing.row(ix), activity: activity, channels: channels, in: listing)
        case let .shelved(ix):
            let row = listing.row(ix)
            rowLink(row) {
                SessionRowView(title: row.plainTitle, row: row, machine: machineLabel(row), clock: store.clock)
            }
            .sessionMoves(row)
            .disabled(!store.hasCurrentList(row.machine))
        case let .more(count, toggle):
            Button { store.toggle(toggle) } label: {
                Text("Show \(count) more")
                    .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                    .contentShape(.rect)
            }
        }
    }

    private func inboxRow(
        _ row: ListRow, activity: InboxActivity?, channels: [UInt32], in listing: SessionListing
    ) -> some View {
        VStack(alignment: .leading, spacing: Space.joined.points) {
            rowLink(row) {
                SessionRowView(title: row.title, row: row, machine: machineLabel(row), clock: store.clock)
            }
            if !channels.isEmpty {
                botChannelsFold(for: row, channels: channels, in: listing)
            }
            if let activity, let detail = activity.detail {
                let requester = activity.onlyRequest.map { listing.row($0) }
                Button {
                    if let requester, !requester.heardOnly {
                        open(.session(requester.key))
                    } else {
                        open(.agents(row.key))
                    }
                } label: {
                    let urgent = detail.kind == .needsYou
                    HStack(alignment: .firstTextBaseline) {
                        StatusLabel(detail.text, systemImage: detail.kind.symbol)
                            .fontWeight(urgent ? .semibold : .regular)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Space.joined.points)
                        Image(systemName: "chevron.forward")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .foregroundStyle(detail.kind.color)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: Control.hitArea.points)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(!store.hasCurrentList(requester?.machine ?? row.machine))
            }
        }
        .sessionMoves(row)
        .disabled(!store.hasCurrentList(row.machine))
    }

    @ViewBuilder
    private func botChannelsFold(for row: ListRow, channels: [UInt32], in listing: SessionListing) -> some View {
        let isExpanded = expandedBots.contains(row.key)
        Button {
            if isExpanded {
                expandedBots.remove(row.key)
            } else {
                expandedBots.insert(row.key)
            }
        } label: {
            HStack(spacing: Space.part.points) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.forward")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(channels.count == 1 ? "1 channel" : "\(channels.count) channels")
                Spacer(minLength: Space.joined.points)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(minHeight: Control.hitArea.points)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(channels.count == 1 ? "1 channel" : "\(channels.count) channels")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

        if isExpanded {
            ForEach(channels, id: \.self) { index in
                let channelRow = listing.row(index)
                rowLink(channelRow) {
                    SessionRowView(
                        title: channelRow.title,
                        row: channelRow,
                        machine: nil,
                        clock: store.clock
                    )
                }
                .padding(.leading, Space.group.points)
            }
        }
    }

    /// `row`'s content, opening its session unless only a machine the app
    /// doesn't reach lists it, as rho-ui's sidebar gives such a row no click.
    @ViewBuilder private func rowLink<Content: View>(_ row: ListRow, @ViewBuilder content: () -> Content) -> some View {
        if row.heardOnly {
            content()
        } else {
            Button { openRow(row) } label: {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func openRow(_ row: ListRow) {
        switch row.bot {
        case .chat(_, standIn: true):
            openBotSession(row) { try await store.openBot(machine: row.machine) }
        case let .channel(openChannelId?):
            openBotSession(row) {
                try await store.openBotChannel(machine: row.machine, channel: openChannelId)
            }
        case .chat(_, standIn: false), .channel(nil), nil:
            open(.session(row.key))
        }
    }

    /// Opens the session the daemon returns. A failed open lands on this
    /// row's session screen, which reports it the way a failed attach does.
    private func openBotSession(_ row: ListRow, _ opening: @escaping () async throws -> SessionKey) {
        Task {
            do {
                open(.session(try await opening()))
            } catch {
                store.noteFailedOpen(row.key, error)
                open(.session(row.key))
            }
        }
    }

    /// A row names its machine only while the list spans several.
    private func machineLabel(_ row: ListRow) -> String? {
        guard filter == nil, store.machines.count > 1 else { return nil }
        return store.machine(row.machine)?.label
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { open(.settings) } label: {
                InboxMark()
                    .contentShape(.rect)
            }
            .accessibilityLabel("Settings")
        }
        .sharedBackgroundVisibility(.hidden)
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
        if store.list.sections.isEmpty && !listed.isEmpty && problems.isEmpty {
            if !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if let filter, let machine = store.machine(filter) {
                ContentUnavailableView("No sessions on \(machine.label)", systemImage: "desktopcomputer")
            } else {
                ContentUnavailableView {
                    Label("No sessions", systemImage: "tray")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.rhoBlue)
                }
            }
        }
    }
}

/// Adding `.searchable` after first pairing puts it at the bottom, even with
/// `.navigationBarDrawer`. Keep the system search bar in the Inbox itself.
private struct InboxSearch: UIViewRepresentable {
    @Binding var query: String

    func makeUIView(context: Context) -> UISearchBar {
        let bar = UISearchBar()
        bar.searchBarStyle = .minimal
        bar.placeholder = "Search"
        bar.enablesReturnKeyAutomatically = false
        bar.autocorrectionType = .no
        bar.delegate = context.coordinator
        return bar
    }

    func updateUIView(_ bar: UISearchBar, context: Context) {
        if bar.text != query { bar.text = query }
    }

    func makeCoordinator() -> Coordinator { Coordinator(query: $query) }

    final class Coordinator: NSObject, UISearchBarDelegate {
        @Binding var query: String

        init(query: Binding<String>) { _query = query }

        func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
            query = searchText
        }

        func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
            searchBar.resignFirstResponder()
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
            Group {
                if failed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.rhoDanger)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: layout[Row.iconColumn])
            .accessibilityHidden(true)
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
