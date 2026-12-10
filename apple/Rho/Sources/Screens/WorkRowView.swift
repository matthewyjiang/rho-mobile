import RhoMobileCore
import SwiftUI

/// A run of tool calls and thoughts, as the desktop draws one (rho-ui's
/// `work.rs`): one line summing it up, which opens into a line per step,
/// each of which opens into its details. While its turn runs and it is
/// folded, the line shows the newest step instead. A row of one step is
/// that step's line.
struct WorkRowView: View {
    let row: WorkRow
    /// Whether it is the newest row of a running turn.
    let live: Bool
    @Binding var folds: Folds
    @ScaledLayout private var layout

    var body: some View {
        if row.steps.count == 1, let only = row.steps.first {
            step(only)
        } else {
            let listed = folds[.row(row.entry)]
            DisclosureGroup(isExpanded: $folds[.row(row.entry)]) {
                ForEach(row.steps, id: \.entry) { step($0) }
                    .padding(.leading, layout[Row.iconColumn] + layout[Space.sibling])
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

    private func step(_ step: WorkStep) -> some View {
        StepView(step: step, open: $folds[.step(step.entry)])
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
    @ScaledLayout private var layout

    var body: some View {
        if step.hasDetails {
            DisclosureGroup(isExpanded: $open) {
                StepDetails(step: step)
                    .padding(.leading, layout[Row.iconColumn] * Row.iconCenterRatio + layout[Space.sibling])
                    .overlay(alignment: .leading) {
                        // A rule hanging under the icon.
                        Rectangle()
                            .fill(.separator)
                            .frame(width: Stroke.hairline.points)
                            .padding(.leading, layout[Row.iconColumn] * Row.iconCenterRatio)
                    }
                    .padding(.bottom, layout[Space.sibling])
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
}

/// A disclosure whose label is a work line: tapping the line opens what
/// it holds below it.
private struct WorkLineDisclosure: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: Space.joined.points) {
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
    @ScaledLayout private var layout

    var body: some View {
        HStack(spacing: layout[Space.sibling]) {
            icon
                .frame(width: layout[Row.iconColumn])
            label
                .lineLimit(1)
                .truncationMode(.tail)
            facts
                .fixedSize()
            if let open { Chevron(open: open) }
            Spacer(minLength: Space.joined.points)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        // As tall as a fold's target, whether or not it opens.
        .frame(minHeight: Control.hitArea.points)
        .accessibilityElement(children: .combine)
    }
}

extension WorkLine where Facts == EmptyView {
    init(open: Bool?, @ViewBuilder icon: () -> Icon, @ViewBuilder label: () -> Label) {
        self.init(open: open, icon: icon, label: label, facts: { EmptyView() })
    }
}

/// The facts short enough for a step's line: lines added and removed, and
/// a short result such as `78 lines`.
private struct LineFacts: View {
    let facts: [ToolFact]
    @ScaledLayout private var layout

    var body: some View {
        HStack(spacing: layout[Space.compact]) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                switch fact {
                case let .changed(added, removed):
                    HStack(spacing: layout[Space.part]) {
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
    let lead: Lead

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
