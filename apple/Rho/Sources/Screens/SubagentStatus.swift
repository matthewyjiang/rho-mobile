import RhoMobileCore
import SwiftUI

/// Where a subagent's session that takes no messages would have its
/// composer: the agent and model it runs as, whether it will take one once
/// its run ends, and how full its context is, as rho-ui's desktop words it
/// (`session_view/subagent.rs`).
struct SubagentStatusLine: View {
    let composing: Composing
    @ScaledLayout private var layout
    @Environment(\.dynamicTypeSize) private var textSize

    /// What the line says of messaging it, in the desktop's exact words.
    private var note: String? {
        switch composing.writer {
        case let .run(continuable, kept):
            if kept { return "Its parent is following it up. Your message is kept; send it once that run ends." }
            return continuable ? "Message it once its run ends" : nil
        case .ended, .person:
            return nil
        }
    }

    /// Whether the person's follow-up is kept while its parent's run
    /// writes the session.
    private var kept: Bool {
        guard case let .run(_, kept) = composing.writer else { return false }
        return kept
    }

    /// The desktop keeps its short note on the line; the kept note, and
    /// every accessibility size, wraps under it on the phone.
    private var stacksNote: Bool {
        note != nil && (textSize.isAccessibilitySize || kept)
    }

    var body: some View {
        // The desktop's one line where it fits; the phone stacks it rather
        // than cut off who the subagent runs as.
        Group {
            if stacksNote {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    horizontal
                    stacked
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, layout[Space.group])
        .padding(.vertical, layout[Space.paneInset])
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.card.points))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Subagent status")
    }

    private var horizontal: some View {
        HStack(spacing: layout[Space.sibling]) {
            icon
            Text(composing.runsAs)
                .fixedSize()
                .accessibilityIdentifier("Subagent runs as")
            Spacer()
            if let note, !stacksNote {
                Text(note)
                    .font(.caption)
                    .fixedSize()
                    .accessibilityIdentifier("Subagent takes messages")
            }
            UsageRing(context: composing.context)
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: layout[Space.part]) {
            HStack(alignment: .top, spacing: layout[Space.sibling]) {
                icon
                Text(composing.runsAs)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("Subagent runs as")
                Spacer()
                UsageRing(context: composing.context)
            }
            if let note {
                Text(note)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("Subagent takes messages")
            }
        }
    }

    private var icon: some View {
        // rho-ui's Lucide Bot, mapped as the Agents button maps it.
        Image(systemName: "person.2")
            .imageScale(.small)
            .accessibilityHidden(true)
    }
}

/// How full the session's context window is, as rho-ui's composer's ring
/// draws it; with no usage or no known window, nothing, as there is no ring
/// to fill.
private struct UsageRing: View {
    let context: ContextUse?
    @ScaledLayout private var layout

    private var percent: UInt64? {
        guard let context, let size = context.size, size > 0 else { return nil }
        let (scaled, overflow) = context.used.multipliedReportingOverflow(by: 100)
        return (overflow ? UInt64.max : scaled) / size
    }

    var body: some View {
        if let percent {
            ZStack {
                Circle()
                    .stroke(.quaternary, lineWidth: layout[StatusLayout.usageRingLine])
                Circle()
                    // Past 100% the model has overrun its window; the ring
                    // can only show it full.
                    .trim(from: 0, to: CGFloat(min(percent, 100)) / 100)
                    .stroke(.secondary, style: StrokeStyle(lineWidth: layout[StatusLayout.usageRingLine], lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: layout[StatusLayout.usageRing], height: layout[StatusLayout.usageRing])
            .accessibilityLabel("Context \(percent)%")
            .accessibilityIdentifier("Subagent context")
        }
    }
}

extension Composing {
    /// "explorer · Claude Opus 5.5 · High": the agent a subagent's session
    /// runs as, then its model summary. The default agent goes unnamed, as
    /// every session the user starts runs as it. "Subagent" while the daemon
    /// has said neither, in rho-ui's words.
    var runsAs: String {
        let agent = agent == "default" ? nil : agent
        let modelParts = [model, reasoning].compactMap(\.self)
        let modelSummary = modelParts.isEmpty ? nil : modelParts.joined(separator: " · ")
        return switch (agent, modelSummary) {
        case let (agent?, model?): "\(agent) · \(model)"
        case let (agent?, nil): agent
        case let (nil, model?): model
        case (nil, nil): "Subagent"
        }
    }

    /// The empty composer's text in a subagent's session whose run ended:
    /// who the message goes to, as rho-ui words it.
    var followUpHint: String {
        "Message \(agent ?? "this agent")"
    }
}
