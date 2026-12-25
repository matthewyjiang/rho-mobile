import RhoMobileCore
import SwiftUI

/// Offers to add a connected machine's linked machines, and shows the active
/// join's rows, retry/pair actions, and Dismiss.
struct LinkedJoinSection: View {
    let machine: MachineSummary
    let onPair: () -> Void
    @Environment(Store.self) private var store
    @ScaledLayout private var layout
    @State private var starting = false

    private var rows: [JoinRow] {
        store.joins[machine.id] ?? []
    }

    private var problem: String? {
        store.joinProblems[machine.id]
    }

    private var isEmpty: Bool {
        store.joinEmpty.contains(machine.id)
    }

    private var visible: Bool {
        (machine.state.isConnected && machine.linksMachines) || !rows.isEmpty || isEmpty || problem != nil
    }

    var body: some View {
        if visible {
            if !rows.isEmpty {
                Section {
                    ForEach(rows, id: \.id) { row in
                        LinkedJoinRow(
                            row: row,
                            onRetry: { store.retryJoin(machine: machine.id, linkedMachine: row.id) },
                            onPair: onPair
                        )
                    }
                    Button("Dismiss") {
                        store.dismissJoin(machine: machine.id)
                    }
                    .frame(minHeight: Control.hitArea.points)
                    .accessibilityIdentifier("join-dismiss")
                } header: {
                    Text("Linked machines")
                } footer: {
                    if let problem {
                        ProblemLabel(problem.sentence)
                    }
                }
            } else {
                Section {
                    Button {
                        start()
                    } label: {
                        HStack(spacing: layout[Space.compact]) {
                            Label("Add linked machines", systemImage: "point.3.connected.trianglepath.dotted")
                            if starting {
                                Spacer()
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .frame(minHeight: Control.hitArea.points)
                    .disabled(starting || !machine.state.isConnected)
                    .accessibilityIdentifier("join-start")
                } footer: {
                    if let problem {
                        ProblemLabel(problem.sentence)
                    } else if isEmpty {
                        Text("No linked machines to add")
                    }
                }
            }
        }
    }

    private func start() {
        guard !starting else { return }
        starting = true
        Task {
            defer { starting = false }
            await store.startJoin(machine: machine.id, deviceName: UIDevice.current.name)
        }
    }
}

private struct LinkedJoinRow: View {
    let row: JoinRow
    let onRetry: () -> Void
    let onPair: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledLayout private var layout

    var body: some View {
        let container: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: layout[Space.part]))
            : AnyLayout(HStackLayout(spacing: layout[Space.group]))
        container {
            HStack(alignment: .top, spacing: layout[Space.group]) {
                JoinStepMark(step: row.step)
                VStack(alignment: .leading, spacing: layout[Row.detail]) {
                    Text(row.name)
                    Text(row.step.statusText)
                        .font(.subheadline)
                        .foregroundStyle(row.step.statusColor)
                    if let detail = row.step.detailText {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch row.step.action {
            case .retry:
                Button("Try again", action: onRetry)
                    .buttonStyle(.borderless)
                    .frame(minHeight: Control.hitArea.points)
                    .accessibilityLabel("Try \(row.name) again")
            case .pair:
                Button("Pair", action: onPair)
                    .buttonStyle(.borderless)
                    .frame(minHeight: Control.hitArea.points)
                    .accessibilityLabel("Pair \(row.name) directly")
            case nil:
                EmptyView()
            }
        }
        .frame(minHeight: Control.hitArea.points)
        .padding(.vertical, layout[Row.detail])
    }
}

private struct JoinStepMark: View {
    let step: JoinStep
    @ScaledLayout private var layout

    var body: some View {
        Group {
            switch step {
            case .pending, .adding:
                ProgressView()
                    .controlSize(.small)
            case .added:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.rhoSuccess)
            case let .notAdded(reason):
                switch reason {
                case .asleep:
                    Image(systemName: "moon.fill")
                        .foregroundStyle(.secondary)
                case .needsUpdate:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.rhoWarning)
                case .vouchBlocked, .staleAcceptance:
                    Image(systemName: "info.circle")
                        .foregroundStyle(Color.rhoWarning)
                case .pairDirectly:
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                case .unreachable, .expired, .failed:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.rhoDanger)
                }
            }
        }
        .font(.subheadline)
        .frame(width: layout[Row.iconColumn])
        .accessibilityHidden(true)
    }
}

private enum JoinRowAction {
    case retry
    case pair
}

private extension JoinStep {
    var statusText: String {
        switch self {
        case .pending: "Pending"
        case .adding: "Adding…"
        case .added: "Added"
        case let .notAdded(reason):
            switch reason {
            case .asleep: "Asleep"
            case .needsUpdate: "Needs rho 3.19"
            case .vouchBlocked, .staleAcceptance: "Auto-pairing blocked"
            case .pairDirectly: "Pair directly"
            case .unreachable: "Unreachable"
            case .expired: "Code expired"
            case .failed: "Failed"
            }
        }
    }

    var statusColor: Color {
        switch self {
        case .pending, .adding: .secondary
        case .added: .rhoSuccess
        case let .notAdded(reason):
            switch reason {
            case .asleep, .pairDirectly: .secondary
            case .needsUpdate, .vouchBlocked, .staleAcceptance: .rhoWarning
            case .unreachable, .expired, .failed: .rhoDanger
            }
        }
    }

    var detailText: String? {
        guard case let .notAdded(reason) = self else { return nil }
        switch reason {
        case let .unreachable(address, why):
            return why.isEmpty ? address : "\(address): \(why)"
        case let .failed(why):
            return why.isEmpty ? nil : why.sentence
        case .asleep, .needsUpdate, .vouchBlocked, .staleAcceptance, .pairDirectly, .expired:
            return nil
        }
    }

    var action: JoinRowAction? {
        guard case let .notAdded(reason) = self else { return nil }
        switch reason {
        case .unreachable, .expired, .failed:
            return .retry
        case .pairDirectly, .vouchBlocked, .staleAcceptance:
            return .pair
        case .asleep, .needsUpdate:
            return nil
        }
    }
}
