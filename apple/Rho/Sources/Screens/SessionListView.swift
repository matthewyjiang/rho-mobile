import RhoMobileCore
import SwiftUI

/// Every machine's sessions, Needs-you first, then working, then the rest
/// by recency, as `ClientEvent.sessionsChanged` ranks them. The machine
/// filter narrows it to one machine's.
struct SessionListView: View {
    @Environment(Store.self) private var store

    @State private var query = ""
    /// The machine the filter narrows the list to.
    @State var filter: String?
    /// The pairing sheet, while it shows.
    @State var pairing: PairView.Start?

    var body: some View {
        list
            .navigationTitle("Sessions")
            .toolbarTitleDisplayMode(.inlineLarge)
            // Under the title, not floating over the list's last rows.
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .toolbar { toolbar }
            .overlay { empty }
            .sheet(item: $pairing) { PairView(start: $0) }
    }

    private var shown: [SessionRow] {
        store.rows.filter { row in
            filter.map { row.machine == $0 } ?? true
                && (query.isEmpty || (row.title ?? "").localizedCaseInsensitiveContains(query)
                    || row.project.localizedCaseInsensitiveContains(query))
        }
    }

    /// The machines this list draws from.
    private var listed: [MachineSummary] {
        store.machines.filter { m in filter.map { m.id == $0 } ?? true }
    }

    /// Why some of the list may not be as the machines have it, by machine:
    /// one that isn't connected, or whose list didn't read, which keeps the
    /// rows it read last.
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
            section("Needs you", shown.filter { $0.activity == .needsYou })
            section("Working", shown.filter { $0.activity == .working })
            section("Recent", shown.filter { $0.activity == .idle })
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder private func section(_ title: String, _ rows: [SessionRow]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows, id: \.key) { row in
                    NavigationLink(value: Route.session(row.key)) {
                        SessionRowView(row: row, machine: machineLabel(row), clock: store.clock)
                    }
                }
            } header: {
                Text(title)
            }
        }
    }

    /// A row names its machine only while the list spans several.
    private func machineLabel(_ row: SessionRow) -> String? {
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
    }

    @ViewBuilder private var empty: some View {
        if store.machines.isEmpty {
            ContentUnavailableView {
                Label("No machines", systemImage: "desktopcomputer")
            } actions: {
                Button("Pair a machine") { pairing = PairView.Start() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        } else if shown.isEmpty && !query.isEmpty {
            ContentUnavailableView.search(text: query)
        } else if shown.isEmpty && problems.isEmpty {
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

    var body: some View {
        HStack(spacing: 10) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.rhoDanger)
            } else {
                ProgressView()
            }
            Text("\(Text(label).fontWeight(.medium))  \(Text(line ?? "").foregroundStyle(.secondary))")
        }
        .font(.subheadline)
        .frame(minHeight: touchTarget)
    }
}

extension MachineStateLine {
    init(machine: MachineSummary) {
        self.init(label: machine.label, line: machine.state.line, failed: machine.state.isFailed)
    }
}
