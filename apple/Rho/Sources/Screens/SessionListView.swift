import RhoMobileCore
import SwiftUI

/// Every machine's sessions, Needs-you first, then working, then the rest
/// by recency, as `ClientEvent.sessionsChanged` ranks them. `machine`
/// narrows it to one machine's, where the machines sit above the list.
struct SessionListView: View {
    @Environment(Store.self) private var store
    let layout: Layout
    /// One machine's sessions only; nil for every machine's.
    var machine: String?
    /// Which rows: all of them, or Needs-you's alone (its own tab).
    var only: Activity?

    @State private var query = ""
    /// The machine the filter narrows the list to.
    @State var filter: String?
    /// The pairing sheet, while it shows.
    @State var pairing: PairView.Start?

    var body: some View {
        list
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inlineLarge)
            .searchable(text: $query, prompt: "Search")
            .toolbar { toolbar }
            .overlay { empty }
            .sheet(item: $pairing) { PairView(start: $0) }
    }

    private var title: String {
        if let machine { return store.machine(machine)?.label ?? machine }
        return only == .needsYou ? "Needs you" : "Sessions"
    }

    /// What the rows this list shows are doing. Where Needs you has its
    /// own tab, the Sessions tab leaves those rows to it.
    private var activities: Set<Activity> {
        if let only { return [only] }
        return layout.needsYou == .tab ? [.working, .idle] : [.needsYou, .working, .idle]
    }

    private var shown: [SessionRow] {
        store.rows.filter { row in
            (machine ?? filter).map { row.machine == $0 } ?? true
                && activities.contains(row.activity)
                && (query.isEmpty || (row.title ?? "").localizedCaseInsensitiveContains(query)
                    || row.project.localizedCaseInsensitiveContains(query))
        }
    }

    /// The machines this list draws from that aren't connected.
    private var troubled: [MachineSummary] {
        store.troubled.filter { m in (machine ?? filter).map { m.id == $0 } ?? true }
    }

    private var list: some View {
        List {
            if !troubled.isEmpty {
                Section {
                    ForEach(troubled) { MachineStateLine(machine: $0) }
                }
            }
            if only == nil {
                section("Needs you", shown.filter { $0.activity == .needsYou })
                section("Working", shown.filter { $0.activity == .working })
                section("Recent", shown.filter { $0.activity == .idle })
            } else {
                section(nil, shown)
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder private func section(_ title: String?, _ rows: [SessionRow]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows, id: \.key) { row in
                    NavigationLink(value: Route.session(row.key)) {
                        SessionRowView(row: row, machine: machineLabel(row), age: store.ago(row.updated))
                    }
                }
            } header: {
                if let title { Text(title) }
            }
        }
    }

    /// A row names its machine only while the list spans several.
    private func machineLabel(_ row: SessionRow) -> String? {
        guard machine == nil, filter == nil, store.machines.count > 1 else { return nil }
        return store.machine(row.machine)?.label
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if layout.machines == .filter, machine == nil, store.machines.count > 1 {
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
        if let machine {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.machine(machine)) {
                    Label("Machine", systemImage: "info.circle")
                }
            }
        }
        if layout.machines == .filter, layout.needsYou == .section, machine == nil {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.machines) {
                    Label("Machines", systemImage: "desktopcomputer")
                }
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
        } else if shown.isEmpty && troubled.isEmpty {
            ContentUnavailableView(
                only == .needsYou ? "Nothing needs you" : "No sessions",
                systemImage: only == .needsYou ? "checkmark.circle" : "bubble.left.and.bubble.right"
            )
        }
    }
}

/// One line saying why a machine isn't connected: the list's and a
/// session's offline state.
struct MachineStateLine: View {
    let machine: MachineSummary

    var body: some View {
        HStack(spacing: 10) {
            if machine.state.isFailed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.rhoDanger)
            } else {
                ProgressView()
            }
            Text("\(Text(machine.label).fontWeight(.medium))  \(Text(machine.state.line ?? "").foregroundStyle(.secondary))")
        }
        .font(.subheadline)
        .frame(minHeight: touchTarget)
    }
}
