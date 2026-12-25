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
    let marker: TranscriptMarker
    @Environment(\.dynamicTypeSize) private var size
    @ScaledLayout private var layout

    var body: some View {
        if row.steps.count == 1, let only = row.steps.first {
            step(only)
        } else {
            let listed = folds[.row(row.entry)]
            DisclosureGroup(isExpanded: $folds[.row(row.entry)]) {
                ForEach(row.steps, id: \.entry) { step($0) }
                    .padding(.leading, layout[size.isAccessibilitySize ? Space.compact : Row.nestedIndent])
            } label: {
                let latest = live && !listed ? row.steps.last : nil
                WorkLine(open: listed, title: Text(latest?.line ?? row.summary.text), preview: latest != nil) {
                    if live { RunningIcon() } else { summaryIcon }
                }
                .fontWeight(.medium)
            }
            .disclosureGroupStyle(.workLine)
        }
    }

    private func step(_ step: WorkStep) -> some View {
        StepView(step: step, open: $folds[.step(step.entry)])
            .background { marker.at(.step(step.entry)) }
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
        WorkLine(
            open: open,
            title: heading(open: open),
            preview: open != true || showsTitleBelow,
            facts: facts
        ) { icon }
    }

    private func heading(open: Bool?) -> Text {
        guard open == true else { return Text(step.line) }
        if step.isThought { return Text("Thought") }
        if case let .tool(tool) = step, case .tool(.execute) = tool.lead,
           let title = tool.title, !title.isEmpty, title.utf8.elementsEqual(tool.line.utf8) {
            return Text("Command").accessibilityLabel(Text(title))
        }
        return Text(step.line)
    }

    private var showsTitleBelow: Bool {
        guard open == true, case let .tool(tool) = step else { return false }
        return tool.title != nil
    }

    private var facts: Text? {
        guard case let .tool(tool) = step else { return nil }
        return tool.facts.reduce(nil as Text?) { result, fact in
            let value: Text
            switch fact {
            case let .changed(added, removed):
                let plus = Text("+\(added)").foregroundStyle(Color.rhoSuccess)
                let minus = Text("−\(removed)").foregroundStyle(Color.rhoDanger)
                value = Text("\(plus) \(minus)")
            case let .stat(text): value = Text(text)
            case .note, .error: return result
            }
            return result.map { Text("\($0)  \(value)") } ?? value
        }
    }

    @ViewBuilder private var icon: some View {
        switch step {
        case .thought: LeadIcon(lead: .tool(.think))
        case let .tool(tool):
            switch tool.status {
            case .pending, .running: RunningIcon()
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

/// A preview is one line, as the desktop cuts a step's, its facts beside the
/// title it truncates (below it at accessibility sizes, which leave no room
/// beside). A summary, or the only copy of an expanded label, is never cut.
private struct WorkLine<Icon: View>: View {
    let open: Bool?
    let title: Text
    let preview: Bool
    var facts: Text? = nil
    @ViewBuilder let icon: Icon
    @Environment(\.dynamicTypeSize) private var size
    @ScaledLayout private var layout

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: layout[Space.compact]) {
            icon.frame(width: layout[Row.iconColumn])
            content.frame(maxWidth: .infinity, alignment: .leading)
            if let open { Chevron(open: open) }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.leading)
        .padding(.vertical, layout[Row.verticalInset])
        .frame(minHeight: Control.hitArea.points)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var content: some View {
        let label = title.lineLimit(preview ? 1 : nil)
        if let facts {
            let detail = facts.font(.caption).monospacedDigit()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: layout[Space.compact]) { label; detail }
                    .fixedSize(horizontal: true, vertical: false)
                if preview && !size.isAccessibilitySize {
                    HStack(spacing: layout[Space.compact]) { label; detail.fixedSize() }
                } else {
                    VStack(alignment: .leading, spacing: layout[Row.detail]) { label; detail }
                }
            }
        } else {
            label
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

/// A spinner where the line's other icons sit. Aligned by its own baseline
/// guide it hangs below the title and makes the line two tall, so a hidden
/// symbol supplies the one the other icons use.
private struct RunningIcon: View {
    var body: some View {
        Image(systemName: "circle")
            .hidden()
            .overlay { ProgressView().controlSize(.small) }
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
            Image(systemName: "nosign").foregroundStyle(Color.rhoWarning).accessibilityLabel("Cancelled")
        }
    }
}
