import RhoMobileCore
import SwiftUI

extension InboxActivity {
    var detail: (kind: MarkKind, text: String)? {
        let progress = total > 0 ? "\(merged) of \(total) merged" : nil
        let kind: MarkKind
        let text: String
        if waiting > 0 {
            kind = .needsYou
            text = waiting == 1 ? "1 needs you" : "\(waiting) need you"
        } else if lost > 0 {
            kind = .cantRestore
            text = "Can't restore"
        } else if failing > 0 {
            kind = .ciFailing
            text = "\(failing) failing"
        } else if done > 0 {
            kind = .done
            text = "\(done) done"
        } else if working > 0 {
            kind = .working
            text = "\(working) working"
        } else {
            return progress.map { (.merged, $0) }
        }
        return (kind, [text, progress].compactMap { $0 }.joined(separator: " · "))
    }
}

struct SessionRowView: View {
    let title: String
    let row: ListRow
    let machine: String?
    let clock: Date?
    @ScaledLayout private var layout

    var body: some View {
        VStack(alignment: .leading, spacing: layout[Space.part]) {
            switch row.bot {
            case let .chat(face, _):
                HStack(spacing: layout[Space.sibling]) {
                    AnimatedBotFace(
                        face: face,
                        size: BotFaceSize.row,
                        typing: row.status?.kind != .working,
                        frozenClock: clock
                    )
                    Text(verbatim: title)
                        .font(.body.weight(row.status?.kind == .needsYou ? .bold : .medium))
                        .lineLimit(1)
                }
            case .channel:
                Text(verbatim: title)
                    .font(.body.weight(row.status?.kind == .needsYou ? .bold : .medium))
                    .lineLimit(1)
            case nil:
                Text(title)
                    .font(.body.weight(row.status?.kind == .needsYou ? .bold : .medium))
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    origin
                    Spacer(minLength: layout[Space.sibling])
                    status
                }
                VStack(alignment: .leading, spacing: layout[Row.detail]) {
                    origin
                    status
                }
            }
            .font(.subheadline)
        }
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, layout[Row.verticalInset])
        .frame(minHeight: Control.hitArea.points)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var origin: some View {
        let parts = [row.projectNames, machine].compactMap { $0 }.filter { !$0.isEmpty }
        if !parts.isEmpty {
            let spoken = row.projects + (machine.map { ["on \($0)"] } ?? [])
            Text(parts.joined(separator: " · "))
                .foregroundStyle(.secondary)
                .accessibilityLabel(spoken.joined(separator: ", "))
        }
    }

    private var status: some View {
        let urgent = row.status?.kind == .needsYou
        return RowStatus(row: row, clock: clock)
            .fontWeight(urgent ? .semibold : nil)
    }
}

/// Inline, without a List label's reserved icon column.
struct StatusLabel: View {
    let text: String
    let systemImage: String
    @ScaledLayout private var layout

    init(_ text: String, systemImage: String) {
        self.text = text
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: layout[Space.part]) {
            Image(systemName: systemImage).accessibilityHidden(true)
            Text(text)
        }
    }
}

/// A session on one line in Agents. Its
/// title, then what it's doing, when it wakes, or its age.
struct LineRowView: View {
    let row: ListRow
    let clock: Date?
    /// Settled or snoozed apart from its family.
    let muted: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledLayout private var layout

    var body: some View {
        // At an accessibility size the status goes on its own line, rather
        // than squeeze the title to nothing beside it.
        let large = typeSize.isAccessibilitySize
        let arrangement = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: layout[Row.detail]))
            : AnyLayout(HStackLayout())
        arrangement {
            Text(row.plainTitle)
                .foregroundStyle(muted ? .secondary : .primary)
                .lineLimit(large ? 2 : 1)
            if !large {
                Spacer(minLength: layout[Space.sibling])
            }
            RowStatus(row: row, clock: clock)
                .font(.subheadline)
                // Whole beside the title; free to wrap under it.
                .fixedSize(horizontal: !large, vertical: false)
        }
        .padding(.vertical, large ? layout[Row.verticalInset] : Space.joined.points)
        .frame(minHeight: Control.hitArea.points)
        .accessibilityElement(children: .combine)
    }
}

/// What a row says at its right, as rho-ui's sidebar says it: a pin, then
/// its status's icon and word; or for a snoozed session, when it wakes;
/// else its age, counted from the real clock a minute at a time.
struct RowStatus: View {
    let row: ListRow
    let clock: Date?
    @ScaledLayout private var layout

    var body: some View {
        HStack(spacing: layout[Space.part]) {
            if row.pinned {
                Image(systemName: "pin")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Pinned")
            }
            if let status = row.status {
                MarkLabel(mark: status)
            } else {
                TimelineView(.everyMinute) { context in
                    let now = Int64((clock ?? context.date).timeIntervalSince1970)
                    if let wakes = row.wakes, wakes > now {
                        StatusLabel(shortSpan(wakes - now), systemImage: "alarm")
                            .foregroundStyle(Color.rhoBlue)
                            .accessibilityLabel("Wakes in \(shortSpan(wakes - now))")
                    } else {
                        Text(shortSpan(now - row.updated))
                            .foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
            }
        }
    }
}

/// A mark's icon and word, in its color, with how far a workstream got
/// before it (and its pull request's state and check dot when present) and
/// what presses under it after, as rho-ui draws a rollup.
struct MarkLabel: View {
    let mark: Mark
    @ScaledLayout private var layout

    var body: some View {
        let hasProgress = mark.progress != nil
        let hasWord = !mark.word.isEmpty
        let hasUnder = mark.under != nil
        let partCount = (hasProgress ? 1 : 0) + (hasWord ? 1 : 0) + (hasUnder ? 1 : 0)
        if partCount > 1 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: layout[Space.part]) {
                    progressBlock
                    if hasProgress && (hasWord || hasUnder) {
                        Text("·").foregroundStyle(.secondary)
                    }
                    wordBlock
                    if hasWord && hasUnder {
                        Text("·").foregroundStyle(.secondary)
                    }
                    underBlock
                }
                if hasProgress && hasWord && hasUnder {
                    VStack(alignment: .leading, spacing: layout[Row.detail]) {
                        HStack(spacing: layout[Space.part]) {
                            progressBlock
                            Text("·").foregroundStyle(.secondary)
                            wordBlock
                        }
                        underBlock
                    }
                }
                VStack(alignment: .leading, spacing: layout[Row.detail]) {
                    progressBlock
                    wordBlock
                    underBlock
                }
            }
        } else {
            HStack(spacing: layout[Space.part]) {
                progressBlock
                wordBlock
                underBlock
            }
        }
    }

    @ViewBuilder private var progressBlock: some View {
        if let progress = mark.progress {
            HStack(spacing: layout[Space.part]) {
                if let state = mark.state {
                    Image(systemName: state.symbol)
                        .imageScale(.small)
                        .foregroundStyle(state.color)
                        .accessibilityHidden(true)
                }
                Text(progress)
                    .foregroundStyle(.secondary)
                if let check = mark.check {
                    CheckDot(check: check)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder private var wordBlock: some View {
        if !mark.word.isEmpty {
            StatusLabel(mark.word, systemImage: mark.kind.symbol)
                .foregroundStyle(mark.kind.color)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder private var underBlock: some View {
        if let under = mark.under {
            StatusLabel(under.word, systemImage: under.kind.symbol)
                .foregroundStyle(under.kind.color)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}

/// The dot of checks beside a pull request's progress: a ring while they
/// run or are unknown, filled once they end, green or red (rho-ui
/// `pr_mark.rs` `dot`).
private struct CheckDot: View {
    let check: Check
    @ScaledLayout private var layout

    var body: some View {
        let size = layout[Row.checkDot]
        Group {
            switch check {
            case .failing:
                Circle().fill(Color.rhoDanger)
            case .passed:
                Circle().fill(Color.rhoSuccess)
            case .running:
                Circle().strokeBorder(Color.rhoWarning, lineWidth: Stroke.hairline.points)
            case .unknown:
                Circle().strokeBorder(.secondary, lineWidth: Stroke.hairline.points)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(check.label)
    }
}

extension Mark {
    /// Whether the mark has anything to draw.
    var hasContent: Bool {
        progress != nil || !word.isEmpty || under != nil
    }
}

extension Check {
    var label: String {
        switch self {
        case .failing: "Checks failing"
        case .running: "Checks running"
        case .passed: "Checks passed"
        case .unknown: "Checks unknown"
        }
    }
}

/// In Agents, a request under the lead that waits on the person:
/// what it asks, over who asks.
struct AskRowView: View {
    let question: String
    let asker: ListRow
    @ScaledLayout private var layout

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: MarkKind.needsYou.symbol)
                .foregroundStyle(MarkKind.needsYou.color)
            VStack(alignment: .leading, spacing: layout[Row.detail]) {
                Text(question)
                    .lineLimit(2)
                Text(asker.plainTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, layout[Row.verticalInset])
        .frame(minHeight: Control.hitArea.points)
        .accessibilityElement(children: .combine)
    }
}

/// In Agents, a workstream: a glyph for an orchestrator or a worker
/// on its own, its title, and what it comes to under it. A finished one is
/// muted.
struct StreamRowView: View {
    let row: ListRow
    let kind: StreamKind
    let mark: Mark

    var body: some View {
        TreeRowView(symbol: kind.symbol, glyph: kind == .orchestrator ? "Orchestrator" : "Worker", row: row, mark: mark)
    }
}

/// A session in a lead's tree, a workstream or a worker under one: `symbol`,
/// its title, and what it comes to under it. A finished one is muted.
struct TreeRowView: View {
    let symbol: String
    /// What the glyph says to VoiceOver.
    let glyph: String
    let row: ListRow
    let mark: Mark
    @ScaledLayout private var layout

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .accessibilityLabel(glyph)
            VStack(alignment: .leading, spacing: layout[Row.detail]) {
                Text(row.plainTitle)
                    .foregroundStyle(row.finished ? .secondary : .primary)
                    .lineLimit(2)
                if mark.hasContent {
                    MarkLabel(mark: mark)
                        .font(.subheadline)
                }
            }
        }
        .padding(.vertical, layout[Row.verticalInset])
        .frame(minHeight: Control.hitArea.points)
        .accessibilityElement(children: .combine)
    }
}

/// A section's header that folds what it heads: what it says, its count,
/// and a chevron, unless the search holds it open.
struct FoldHeader<Title: View>: View {
    let fold: ListFold
    let count: UInt32
    let toggle: () -> Void
    @ViewBuilder let title: Title
    @ScaledLayout private var layout

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: layout[Space.compact]) {
                title
                Spacer(minLength: layout[Space.sibling])
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if fold != .held {
                    Chevron(open: fold == .open)
                }
            }
            .contentShape(.rect)
            .frame(minHeight: Control.hitArea.points)
        }
        .buttonStyle(.plain)
        .disabled(fold == .held)
        .font(.subheadline.weight(.semibold))
        .textCase(nil)
        .accessibilityValue(fold == .closed ? "Folded" : "Open")
    }
}

struct InboxHeader<Title: View>: View {
    let fold: ListFold
    let count: UInt32
    var waiting: UInt32 = 0
    var done: UInt32 = 0
    let toggle: () -> Void
    @ViewBuilder let title: Title
    @ScaledLayout private var layout

    var body: some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: layout[Space.part]) {
                HStack(spacing: layout[Space.sibling]) {
                    title
                    Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
                    Spacer(minLength: Space.joined.points)
                    if fold != .held {
                        Image(systemName: fold == .closed ? "chevron.forward" : "chevron.down")
                            .imageScale(.small)
                            .foregroundStyle(Color.rhoBlue)
                            .accessibilityHidden(true)
                    }
                }
                if fold == .closed && (waiting > 0 || done > 0) {
                    ViewThatFits(in: .horizontal) {
                        HStack { tally }
                        VStack(alignment: .leading) { tally }
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .frame(minHeight: Control.hitArea.points)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(fold == .held)
        .accessibilityValue(fold == .closed ? "Folded" : "Open")
    }

    @ViewBuilder private var tally: some View {
        if waiting > 0 {
            Text(waiting == 1 ? "1 needs you" : "\(waiting) need you")
                .foregroundStyle(Color.rhoWarning)
        }
        if done > 0 { Text("\(done) done").foregroundStyle(.secondary) }
    }
}

extension ListRow {
    var key: SessionKey { SessionKey(machine: machine, id: id) }
}

// rho-ui's icons (Lucide, `sidebar.rs` `status_icon`, `lead_card.rs`
// `phase_mark` and `stream_glyph`, `pr_mark.rs`), each as the closest SF
// Symbol, in its theme's colors.
extension MarkKind {
    var symbol: String {
        switch self {
        case .needsYou: "exclamationmark.circle" // CircleAlert
        case .cantRestore, .conflicts: "exclamationmark.triangle" // TriangleAlert
        case .working, .ciRunning: "circle.dashed" // CircleDashed
        case .asking: "questionmark.bubble" // MessageCircleQuestionMark
        case .waiting, .queued: "hourglass" // Hourglass
        case .watching: "eye" // Eye
        case .done, .ciPassed: "checkmark.circle" // CircleCheck
        case .ciUnknown: "questionmark.circle" // CircleQuestionMark
        case .finished: "checkmark" // Check
        case .failed, .ciFailing: "xmark.circle" // CircleX
        case .stopped: "circle.slash" // CircleSlash
        case .merged, .ready: "arrow.triangle.merge" // GitMerge
        case .open, .draft, .closed: "arrow.triangle.pull" // GitPullRequest and its kin
        case .idle: "circle" // Circle
        }
    }

    var color: Color {
        switch self {
        case .needsYou, .cantRestore, .conflicts: .rhoWarning
        case .working, .asking: .rhoBlue
        case .done, .ciPassed, .open, .ready: .rhoSuccess
        case .failed, .ciFailing, .closed: .rhoDanger
        case .merged: .rhoMerged
        case .waiting, .queued, .watching, .finished, .stopped, .ciRunning, .ciUnknown, .draft, .idle: .secondary
        }
    }
}

extension StreamKind {
    var symbol: String {
        switch self {
        case .orchestrator: "point.3.connected.trianglepath.dotted" // Network
        case .worker: "arrow.triangle.pull" // GitPullRequest
        }
    }
}

extension Part {
    /// The icon of the shelf or move that puts a session on it (rho-ui
    /// `sidebar.rs`).
    var symbol: String {
        switch self {
        case .active: "arrow.uturn.backward" // Undo2, Restore
        case .working: "circle.dashed" // CircleDashed
        case .snoozed: "alarm" // AlarmClock
        case .settled: "checkmark" // Check, Settle
        }
    }
}
