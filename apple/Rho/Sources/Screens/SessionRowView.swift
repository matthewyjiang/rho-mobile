import RhoMobileCore
import SwiftUI

/// A lead's or an active session's row, as the desktop's sidebar draws it:
/// the projects it works in and what it's doing, or how long ago it last
/// changed, then its title.
struct SessionRowView: View {
    let row: ListRow
    /// The machine's label, shown when the list spans more than one.
    let machine: String?
    /// The time the mockups' clock stands at; nil follows the real one.
    let clock: Date?
    @ScaledLayout private var layout

    var body: some View {
        VStack(alignment: .leading, spacing: layout[Space.part]) {
            HStack {
                // Each part shows whole or not at all, never cut mid-word:
                // the machine gives way first, then the projects' names,
                // down to the first one's, which the badges still show.
                ViewThatFits(in: .horizontal) {
                    if let machine { projectLine(names: row.projectNames, machine: machine) }
                    projectLine(names: row.projectNames, machine: nil)
                    if row.projects.count > 1 { projectLine(names: row.projects[0], machine: nil) }
                    projectLine(names: nil, machine: nil)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(projectsLabel)
                Spacer(minLength: layout[Space.sibling])
                RowStatus(row: row, clock: clock)
                    .fixedSize()
            }
            .font(.subheadline)
            .lineLimit(1)
            Text(row.title)
                .fontWeight(row.status?.kind == .needsYou ? .semibold : .regular)
                .lineLimit(2)
        }
        .padding(.vertical, layout[Row.verticalInset])
        .frame(minHeight: Control.hitArea.points)
        .accessibilityElement(children: .combine)
    }

    /// The line with `names` beside the badges, and `machine` if any.
    private func projectLine(names: String?, machine: String?) -> some View {
        HStack(spacing: layout[Space.sibling]) {
            if !row.projects.isEmpty {
                ProjectStack(projects: row.projects)
            }
            if let names, !names.isEmpty {
                Text(names)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if let machine {
                Label(machine, systemImage: "desktopcomputer")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
    }

    /// What VoiceOver reads of the line, whichever part of it shows: every
    /// project, and the machine.
    private var projectsLabel: String {
        let projects = row.projects.joined(separator: ", ")
        guard let machine else { return projects }
        return projects.isEmpty ? "on \(machine)" : "\(projects), on \(machine)"
    }
}

/// A session on one line: under its starter's fold, or on a shelf. Its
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
                        Label(shortSpan(wakes - now), systemImage: "alarm")
                            .labelStyle(.titleAndIcon)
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
/// before it, muted, as rho-ui draws a rollup.
struct MarkLabel: View {
    let mark: Mark
    @ScaledLayout private var layout

    var body: some View {
        HStack(spacing: layout[Space.part]) {
            if let progress = mark.progress {
                Text(progress)
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.secondary)
            }
            Label(mark.word, systemImage: mark.kind.symbol)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(mark.kind.color)
        }
    }
}

/// In a lead's card, a request under the lead that waits on the person:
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

/// In a lead's card, a workstream: a glyph for an orchestrator or a worker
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
                MarkLabel(mark: mark)
                    .font(.subheadline)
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

/// A line that folds the sessions under it, indented as they are: a fold,
/// a settled line, a lead's done line. A tap opens or closes it, unless
/// the search holds it open.
struct FoldLine<Title: View>: View {
    let fold: ListFold
    let toggle: () -> Void
    @ViewBuilder let title: Title
    @ScaledLayout private var layout

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: layout[Space.compact]) {
                if fold != .held {
                    Chevron(open: fold == .open)
                }
                title
                Spacer(minLength: Space.joined.points)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .contentShape(.rect)
            .frame(minHeight: Control.hitArea.points)
        }
        .buttonStyle(.plain)
        .disabled(fold == .held)
        .accessibilityValue(fold == .closed ? "Folded" : "Open")
    }
}

/// "· 1 needs you · 2 working": each that counts any, in its mark's
/// color, as rho-ui's fold lines say them.
struct Tally: View {
    var waiting: UInt32 = 0
    var done: UInt32 = 0
    var working: UInt32 = 0

    var body: some View {
        part(waiting, waiting > 1 ? "need you" : "needs you", .needsYou)
        part(done, "done", .done)
        part(working, "working", .working)
    }

    @ViewBuilder private func part(_ count: UInt32, _ word: String, _ mark: MarkKind) -> some View {
        if count > 0 {
            Text("· \(count) \(word)")
                .foregroundStyle(mark.color)
        }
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
        case .cantRestore: "exclamationmark.triangle" // TriangleAlert
        case .working, .ciRunning: "circle.dashed" // CircleDashed
        case .asking: "questionmark.bubble" // MessageCircleQuestionMark
        case .waiting, .queued: "hourglass" // Hourglass
        case .watching: "eye" // Eye
        case .done, .ciPassed: "checkmark.circle" // CircleCheck
        case .finished: "checkmark" // Check
        case .failed, .ciFailing: "xmark.circle" // CircleX
        case .stopped: "circle.slash" // CircleSlash
        case .merged: "arrow.triangle.merge" // GitMerge
        case .open, .draft, .closed: "arrow.triangle.pull" // GitPullRequest and its kin
        case .idle: "circle" // Circle
        }
    }

    var color: Color {
        switch self {
        case .needsYou, .cantRestore: .rhoNeedsYou
        case .working, .asking: .rhoBlue
        case .done, .ciPassed, .open: .rhoSuccess
        case .failed, .ciFailing, .closed: .rhoDanger
        case .merged: .purple
        case .waiting, .queued, .watching, .finished, .stopped, .ciRunning, .draft, .idle: .secondary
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

extension Shelf {
    /// The icon of the move that puts a session on it (rho-ui `sidebar.rs`
    /// `ShelfAction::icon`).
    var symbol: String {
        switch self {
        case .active: "arrow.uturn.backward" // Undo2, Restore
        case .snoozed: "alarm" // AlarmClock
        case .settled: "checkmark" // Check, Settle
        }
    }
}
