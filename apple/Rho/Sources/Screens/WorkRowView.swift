import RhoMobileCore
import SwiftUI

/// A run of tool calls and thoughts, as the desktop draws one (rho-ui's
/// `work.rs`): one line summing it up, which opens into a line per step,
/// each of which opens into its details. While its turn runs and it is
/// folded, the line shows the newest step instead. A row of one step is
/// that step's line.
struct WorkRowView: View {
    let row: WorkRow
    let index: Int
    /// Whether it is the newest row of a running turn.
    let live: Bool
    @Binding var folds: Folds
    @ScaledMetric(relativeTo: .subheadline) private var iconColumn = WorkLayout.iconColumn

    var body: some View {
        if row.steps.count == 1, let only = row.steps.first {
            step(only, at: 0)
        } else {
            let listed = folds[.row(index)]
            DisclosureGroup(isExpanded: $folds[.row(index)]) {
                ForEach(row.steps.indices, id: \.self) { step(row.steps[$0], at: $0) }
                    .padding(.leading, iconColumn + WorkLayout.gap)
            } label: {
                WorkLine(open: listed) {
                    if live { ProgressView().controlSize(.small) } else { summaryIcon }
                } label: {
                    // Listed, the newest step is right below, so the line
                    // sums up the row instead.
                    Text(live && !listed ? row.steps.last.map(\.line) ?? "" : row.summary.text)
                }
            }
            .disclosureGroupStyle(.workLine)
        }
    }

    private func step(_ step: WorkStep, at position: Int) -> some View {
        StepView(step: step, open: $folds[.step(row: index, step: position)])
    }

    /// How the worst call ended, if badly, else what the row mostly did.
    @ViewBuilder private var summaryIcon: some View {
        if let ended = row.worstEnding {
            EndedIcon(ending: ended)
        } else {
            LeadIcon(lead: row.summary.lead ?? .tool(.think))
        }
    }
}

/// One step: its line, which opens into its details when it has any.
private struct StepView: View {
    let step: WorkStep
    @Binding var open: Bool
    @ScaledMetric(relativeTo: .subheadline) private var iconColumn = WorkLayout.iconColumn

    var body: some View {
        if hasDetails {
            DisclosureGroup(isExpanded: $open) {
                StepDetails(step: step)
                    .padding(.leading, iconColumn / 2 + WorkLayout.gap)
                    .overlay(alignment: .leading) {
                        // A rule hanging under the icon.
                        Rectangle().fill(.separator).frame(width: 1).padding(.leading, iconColumn / 2)
                    }
                    .padding(.bottom, 8)
            } label: {
                line(open: open)
            }
            .disclosureGroupStyle(.workLine)
        } else {
            line(open: nil)
        }
    }

    private func line(open: Bool?) -> some View {
        WorkLine(open: open) {
            icon
        } label: {
            // An open thought's text is right below.
            Text(open == true && step.isThought ? "Thought" : step.line)
        } facts: {
            if case let .tool(tool) = step { LineFacts(facts: tool.facts) }
        }
    }

    @ViewBuilder private var icon: some View {
        switch step {
        case .thought: LeadIcon(lead: .tool(.think))
        case let .tool(tool):
            switch tool.status {
            case .pending, .running: ProgressView().controlSize(.small)
            case .done: LeadIcon(lead: tool.lead)
            case .failed: EndedIcon(ending: .failed)
            case .cancelled: EndedIcon(ending: .cancelled)
            }
        }
    }

    private var hasDetails: Bool {
        switch step {
        case let .thought(_, text):
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case let .tool(tool):
            let hasNotes = tool.facts.contains { fact in
                switch fact {
                case .note, .error: true
                case .changed, .stat: false
                }
            }
            return tool.body != .none || !tool.diffs.isEmpty || tool.title != nil || hasNotes
        }
    }
}

private extension WorkStep {
    /// The step in one line.
    var line: String {
        switch self {
        case let .thought(line, _): line
        case let .tool(tool): tool.line
        }
    }

    var isThought: Bool {
        if case .thought = self { true } else { false }
    }
}

/// A disclosure whose label is a work line: tapping the line opens what
/// it holds below it.
private struct WorkLineDisclosure: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FoldButton(open: configuration.$isExpanded) { configuration.label }
            if configuration.isExpanded {
                configuration.content
            }
        }
    }
}

private extension DisclosureGroupStyle where Self == WorkLineDisclosure {
    static var workLine: WorkLineDisclosure { WorkLineDisclosure() }
}

/// A work row's or a step's line: an icon column, so labels line up, the
/// label, facts that never truncate, and a chevron when it opens.
private struct WorkLine<Icon: View, Label: View, Facts: View>: View {
    /// Whether what it opens shows; nil when it opens nothing.
    let open: Bool?
    @ViewBuilder let icon: Icon
    @ViewBuilder let label: Label
    @ViewBuilder var facts: Facts
    @ScaledMetric(relativeTo: .subheadline) private var iconColumn = WorkLayout.iconColumn

    var body: some View {
        HStack(spacing: WorkLayout.gap) {
            icon
                .frame(width: iconColumn)
            label
                .lineLimit(1)
                .truncationMode(.tail)
            facts
                .fixedSize()
            if let open { Chevron(open: open) }
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(minHeight: touchTarget)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

extension WorkLine where Facts == EmptyView {
    init(open: Bool?, @ViewBuilder icon: () -> Icon, @ViewBuilder label: () -> Label) {
        self.init(open: open, icon: icon, label: label, facts: { EmptyView() })
    }
}

/// Where a work line's parts go, which the steps and details under it
/// line up with.
private enum WorkLayout {
    /// The icon column at the default text size; it grows with the text.
    static let iconColumn: CGFloat = 22
    static let gap: CGFloat = 8
}

/// The facts short enough for a step's line: lines added and removed, and
/// a short result such as `78 lines`.
private struct LineFacts: View {
    let facts: [ToolFact]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                switch fact {
                case let .changed(added, removed):
                    HStack(spacing: 4) {
                        Text("+\(added)").foregroundStyle(Color.rhoSuccess)
                        Text("−\(removed)").foregroundStyle(Color.rhoDanger)
                    }
                    .monospacedDigit()
                case let .stat(text): Text(text)
                case .note, .error: EmptyView()
                }
            }
        }
    }
}

/// What a kind of action looks like, as the desktop's icons say it.
private struct LeadIcon: View {
    let lead: WorkLead

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch lead {
        case .sessions: "bubble.left.and.bubble.right"
        case .tool(.read): "eye"
        case .tool(.edit): "square.and.pencil"
        case .tool(.search): "magnifyingglass"
        case .tool(.execute): "terminal"
        case .tool(.think): "brain"
        case .tool(.fetch): "globe"
        case .tool(.other): "wrench.and.screwdriver"
        }
    }
}

/// The icon of a call that ended badly: failed, or stopped by a cancel.
private struct EndedIcon: View {
    let ending: BadEnding

    var body: some View {
        switch ending {
        case .failed:
            Image(systemName: "xmark.circle").foregroundStyle(Color.rhoDanger).accessibilityLabel("Failed")
        case .cancelled:
            Image(systemName: "nosign").foregroundStyle(Color.rhoNeedsYou).accessibilityLabel("Cancelled")
        }
    }
}
