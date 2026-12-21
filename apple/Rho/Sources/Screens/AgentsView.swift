import RhoMobileCore
import SwiftUI

/// A session's agents, as rho-ui's desktop lists them in its Agents tab
/// (`Client.agents`): a lead's whole tree, the requests under it that wait
/// on the person first, then each workstream over its workers, then its
/// own subagents; another session's children, by what they need. The
/// finished part starts folded, as on the desktop. A row opens its
/// session, so a worker can be watched and stopped.
struct AgentsView: View {
    let key: SessionKey
    @Environment(Store.self) private var store
    /// Whether the finished part shows its rows.
    @State private var finishedOpen: Bool
    @ScaledLayout private var layout

    init(key: SessionKey, seed: Seed = Seed()) {
        self.key = key
        _finishedOpen = State(initialValue: seed.finishedOpen)
    }

    var body: some View {
        // One listing for every line, so each finds its row in it.
        let agents = store.agents[key]
        List {
            if let agents {
                ForEach(agents.parts, id: \.part) { part in
                    Section {
                        if part.part != .finished || finishedOpen {
                            ForEach(part.lines, id: \.id) { entry in
                                line(entry.item, in: agents)
                                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                            }
                        }
                    } header: {
                        header(part)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Agents")
        .navigationSubtitle(store.row(key)?.plainTitle ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A part's header: its title; the finished part's folds it, with its
    /// count.
    @ViewBuilder private func header(_ part: AgentsPart) -> some View {
        if part.part == .finished {
            FoldHeader(fold: finishedOpen ? .open : .closed, count: part.count, toggle: {
                withAnimation(.snappy) { finishedOpen.toggle() }
            }) {
                Text(part.title)
            }
            .accessibilityIdentifier("agents-finished")
        } else {
            Text(part.title)
        }
    }

    @ViewBuilder private func line(_ item: AgentItem, in agents: AgentsListing) -> some View {
        switch item {
        case let .ask(ix, _, question):
            let row = agents.row(ix)
            NavigationLink(value: Route.session(row.key)) {
                AskRowView(question: question, asker: row)
            }
        case let .stream(ix, kind, mark):
            let row = agents.row(ix)
            NavigationLink(value: Route.session(row.key)) {
                StreamRowView(row: row, kind: kind, mark: mark)
            }
        case let .worker(ix, mark):
            let row = agents.row(ix)
            NavigationLink(value: Route.session(row.key)) {
                // rho-ui's `Circle` (Lucide), with no pull request to mark.
                TreeRowView(symbol: "circle", glyph: "Worker", row: row, mark: mark)
                    .padding(.leading, layout[Row.nestedIndent])
            }
        case let .agent(ix, role):
            let row = agents.row(ix)
            NavigationLink(value: Route.session(row.key)) {
                HStack {
                    Image(systemName: role.symbol)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(role.label)
                    LineRowView(row: row, clock: store.clock, muted: false)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The session screen's way to its agents: rho-ui's Agents tab icon, and
/// how many there are once there are any, as its label counts them.
struct AgentsButton: View {
    let key: SessionKey
    let count: UInt32
    @ScaledLayout private var layout

    var body: some View {
        NavigationLink(value: Route.agents(key)) {
            HStack(spacing: layout[Space.part]) {
                Image(systemName: "person.2") // Bot: SF Symbols has no robot
                if count > 0 {
                    Text("\(count)").monospacedDigit()
                }
            }
            .font(.subheadline)
            .imageScale(.small)
        }
        .accessibilityLabel("Agents")
        .accessibilityIdentifier("session-agents")
        .accessibilityValue(count > 0 ? "\(count)" : "")
    }
}

extension AgentsListing {
    /// The row an item points at.
    func row(_ index: UInt32) -> ListRow { rows[Int(index)] }
}

// rho-ui's `ends_mark` (`sidebar/children.rs`, Lucide), as the closest SF
// Symbol, with what it says.
extension ChildRole {
    var symbol: String {
        switch self {
        case .delegated: "arrow.turn.down.left" // CornerDownLeft
        case .started: "message" // MessageSquare
        }
    }

    var label: String {
        switch self {
        case .delegated: "Result returns here"
        case .started: "Kept as a session"
        }
    }
}
