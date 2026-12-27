import RhoMobileCore
import SwiftUI
import Textual

/// Measure only the same row (or visible step of a joined run) on both
/// sides of a page. Late layout callbacks carry their original request.
struct TranscriptMarker {
    enum Target: Equatable { case row(UInt32), step(UInt32) }
    let target: Target?
    let page: UInt64?
    let retained: Target?
    let restoration: UInt64?
    let measure: (CGFloat, UInt64?, UInt64?) -> Void

    @ViewBuilder func at(_ location: Target) -> some View {
        if location == target || location == retained {
            Color.clear.onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .named("transcript")).minY
            } action: { y in
                if location == target { measure(y, page, nil) }
                if location == retained { measure(y, page, restoration) }
            }
            .id(location == retained ? restoration : nil)
        }
    }
}

/// A session's rows, turn by turn. Under each prompt a header says
/// "Working for 38s" while the turn runs; once it finishes, "Worked for
/// 39s", and the turn's working folds behind it, leaving the reply below.
struct TranscriptView<History: View>: View {
    let timeline: LoadedTimeline
    let session: SessionKey
    @Binding var folds: Folds
    /// The time a running turn counts to, when the clock stands still, as
    /// in the mockups; nil follows the real one.
    let clock: Date?
    let showingInput: Bool
    /// Whether the session opened on its newest rows, so a long message
    /// draws those first.
    var opensAtBottom = true
    let marker: TranscriptMarker
    @ViewBuilder var history: History
    @ScaledLayout private var layout
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.pictureSource) private var pictures

    var body: some View {
        // One lazy stack, as the scroll view's child, so a long message's
        // blocks and earlier turns stay unbuilt off screen.
        LazyVStack(alignment: .leading, spacing: Space.joined.points) {
            history
            if let chat = timeline.botChat {
                BotChatTranscript(chat: chat, session: session, folds: $folds, marker: marker)
                    .padding(.bottom, layout[Space.group])
                TurnLine(state: timeline.state, showingInput: showingInput)
            } else {
                ForEach(flatItems) { item in
                    itemView(item)
                        .padding(.bottom, spacing(after: item))
                }
                TurnLine(state: timeline.state, showingInput: showingInput)
            }
        }
        .accessibilityElement(children: .contain)
        .textual.textSelection(.enabled)
    }

    @ViewBuilder private func itemView(_ item: Item) -> some View {
        switch item {
        case let .row(_, ix):
            row(ix)
        case let .working(_, turn):
            WorkingHeader(turn: turn, clock: clock)
        case let .fold(fold, label):
            FoldButton(open: $folds[fold]) {
                TurnHeader(label: label, open: folds[fold])
            }
        case let .userImages(_, ix):
            userImages(ix)
        case let .markdownBlock(_, ix, block, count, user):
            markdownBlock(ix, block: block, count: count, user: user)
        }
    }

    private enum Item: Identifiable {
        case row(entry: UInt32, index: Int)
        case working(entry: UInt32?, turn: RunningTurn)
        case fold(Fold, label: String)
        case userImages(entry: UInt32, index: Int)
        case markdownBlock(entry: UInt32, index: Int, block: Int, count: Int, user: Bool)

        enum ID: Hashable {
            case row(UInt32)
            case working(UInt32?)
            case fold(Fold)
            case userImages(UInt32)
            case markdownBlock(UInt32, Int)
        }

        var id: ID {
            switch self {
            case let .row(entry, _): .row(entry)
            case let .working(entry, _): .working(entry)
            case let .fold(fold, _): .fold(fold)
            case let .userImages(entry, _): .userImages(entry)
            case let .markdownBlock(entry, _, block, _, _): .markdownBlock(entry, block)
            }
        }
    }

    /// Earlier turns, then the latest, with a long Markdown message split
    /// into one item per top-level block.
    private var flatItems: [Item] {
        let split = splitItems
        return (split.earlier + split.latest).flatMap(expand)
    }

    private func expand(_ item: Item) -> [Item] {
        guard case let .row(entry, ix) = item, let text = markdownText(ix) else { return [item] }
        let blocks = MarkdownBlocks.blocks(in: text)
        guard blocks.count > MarkdownBlocks.lazyAfter else { return [item] }
        var items: [Item] = []
        let user: Bool
        if case let .user(_, _, images, origin) = timeline.rows[ix], origin == nil {
            user = true
            if !images.isEmpty { items.append(.userImages(entry: entry, index: ix)) }
        } else {
            user = false
        }
        for block in blocks.indices {
            items.append(.markdownBlock(entry: entry, index: ix, block: block, count: blocks.count, user: user))
        }
        return items
    }

    private func markdownText(_ ix: Int) -> String? {
        switch timeline.rows[ix] {
        case let .user(_, text, _, origin) where origin == nil && !text.isEmpty:
            return text
        case let .agent(_, text):
            return text
        default:
            return nil
        }
    }

    private func spacing(after item: Item) -> CGFloat {
        if case let .markdownBlock(_, ix, block, count, _) = item, block + 1 < count,
           let text = markdownText(ix)
        {
            return Markdown.gap(after: block, in: MarkdownBlocks.blocks(in: text), typeSize: typeSize)
        }
        return layout[Space.group]
    }

    /// Earlier turns, then the latest, so a long message can expand into
    /// one lazy row per Markdown block.
    private var splitItems: (earlier: [Item], latest: [Item]) {
        var earlier: [Item] = []
        var latest: [Item] = []
        let lastTurn = timeline.turns.indices.last
        earlier.reserveCapacity(timeline.rows.count + timeline.turns.count)
        for ix in timeline.preamble {
            earlier.append(.row(entry: timeline.rows[ix].entry, index: ix))
        }
        for (index, turn) in timeline.turns.enumerated() {
            let running = timeline.state.runningTurn.flatMap { $0.index == UInt32(index) ? $0 : nil }
            let rows = turn.rows.indices
            guard let prompt = rows.first else { continue }
            let promptEntry = timeline.rows[prompt].entry
            let fold = timeline.fold(of: turn)
            let isLatest = index == lastTurn
            func append(_ item: Item) {
                if isLatest { latest.append(item) } else { earlier.append(item) }
            }
            append(.row(entry: promptEntry, index: prompt))
            if let running {
                append(.working(entry: promptEntry, turn: running))
            } else if turn.working != nil {
                append(.fold(fold, label: worked(turn)))
            }
            for ix in rows.dropFirst() where running != nil || folds[fold] || !isFolded(ix, in: turn) {
                append(.row(entry: timeline.rows[ix].entry, index: ix))
            }
        }
        // A turn whose prompt hasn't come back from the daemon yet.
        if let running = timeline.state.runningTurn, running.index == nil {
            latest.append(.working(entry: nil, turn: running))
        }
        return (earlier, latest)
    }

    /// Whether row `ix` of finished `turn` folds behind its header: those
    /// of its working, but for the ones that stay showing, as compactions,
    /// handoffs and children's cards do.
    private func isFolded(_ ix: Int, in turn: Turn) -> Bool {
        // rho-ui-core: `folds_in_working` doesn't keep a user message with
        // an origin out of the fold yet; rho-ui's rail says it never folds.
        if case let .user(_, _, _, origin) = timeline.rows[ix], origin != nil { return false }
        return turn.working?.indices.contains(ix) == true && !turn.pinned.contains(UInt32(ix))
    }

    private func worked(_ turn: Turn) -> String {
        turn.took.map { "Worked for \(tookText(took: $0))" } ?? "Worked"
    }

    private func row(_ ix: Int) -> some View {
        content(ix).background { marker.at(.row(timeline.rows[ix].entry)) }
    }

    @ViewBuilder private func userImages(_ ix: Int) -> some View {
        if case let .user(_, _, images, _) = timeline.rows[ix] {
            PictureTiles(images: images, label: "Attached image", alignment: .trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, layout[TranscriptLayout.promptOuterMargin])
        }
    }

    @ViewBuilder private func markdownBlock(_ ix: Int, block: Int, count: Int, user: Bool) -> some View {
        if let text = markdownText(ix) {
            let blocks = MarkdownBlocks.blocks(in: text)
            let entry = timeline.rows[ix].entry
            let content = MarkdownBlockSlot(
                block: blocks[block], text: text, entry: entry,
                index: block, count: count, opensAtBottom: opensAtBottom
            )
            .font(.subheadline)
            Group {
                if user {
                    content
                        .padding(.horizontal, layout[TranscriptLayout.promptHorizontalInset])
                        .padding(.top, promptTopInset(block))
                        .padding(.bottom, promptBottomInset(block, count: count))
                        .background(Color.rhoAccent.opacity(0.12), in: bubbleShape(block: block, count: count))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.leading, layout[TranscriptLayout.promptOuterMargin])
                } else {
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background { marker.at(.row(entry)) }
            .background(alignment: .bottom) {
                if block + 1 == count, text.utf8.contains("![".utf8), let pictures {
                    PictureMentions(
                        pictures: pictures.pictures,
                        mentions: pictures.pictures.mentioned(in: pictures.session, entry: entry)
                    )
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(user ? "own-message" : "Message")
        }
    }

    private func promptTopInset(_ block: Int) -> CGFloat {
        block == 0 ? layout[TranscriptLayout.promptVerticalInset] : layout[Space.joined]
    }

    private func promptBottomInset(_ block: Int, count: Int) -> CGFloat {
        block + 1 == count ? layout[TranscriptLayout.promptVerticalInset] : layout[Space.joined]
    }

    private func bubbleShape(block: Int, count: Int) -> UnevenRoundedRectangle {
        let radius = Radius.promptBubble.points
        let square = Space.joined.points
        let top = block == 0 ? radius : square
        let bottom = block + 1 == count ? radius : square
        return UnevenRoundedRectangle(
            topLeadingRadius: top,
            bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom,
            topTrailingRadius: top
        )
    }

    @ViewBuilder private func content(_ ix: Int) -> some View {
        switch timeline.rows[ix] {
        case let .user(entry, text, images, origin):
            if let origin {
                MessageRow(
                    entry: entry, text: text, images: images, origin: origin, machine: session.machine,
                    open: $folds[.message(entry)]
                )
            } else {
                // Its images in a row against its edge, above its text, as the
                // desktop draws a prompt's attachments. The prose is at the work
                // lines' size, as the desktop sets them: at body size it read
                // oversized on a phone.
                VStack(alignment: .trailing, spacing: layout[Space.compact]) {
                    PictureTiles(images: images, label: "Attached image", alignment: .trailing)
                    if !text.isEmpty {
                        Markdown(text: text, entry: entry)
                            .font(.subheadline)
                            .padding(.horizontal, layout[TranscriptLayout.promptHorizontalInset])
                            .padding(.vertical, layout[TranscriptLayout.promptVerticalInset])
                            .background(Color.rhoAccent.opacity(0.12), in: .rect(cornerRadius: Radius.promptBubble.points))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, layout[TranscriptLayout.promptOuterMargin])
                .accessibilityIdentifier("own-message")
            }
        case let .agent(entry, text):
            Markdown(text: text, entry: entry)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        case let .notice(entry, lines, detail):
            NoticeView(lines: lines, detail: detail, open: $folds[.notice(entry)])
        case let .compaction(_, before, after):
            Divided {
                Text(before == after
                    ? "Context unchanged by compaction" : "Context compacted · \(before) → \(after) messages")
            }
            .accessibilityElement(children: .combine)
        case let .handoff(handoff):
            HandoffRowView(row: handoff)
        case let .child(_, label):
            Label(label, systemImage: "arrow.turn.down.right")
                .font(.subheadline)
                .lineLimit(2)
                .padding(.horizontal, layout[TranscriptLayout.childCardInset])
                .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                .background(.fill.quaternary, in: .rect(cornerRadius: Radius.rowCard.points))
        case let .wake(_, returned, explained):
            // A card right above it says why rho went on.
            if !explained {
                Label(wakeText(returned), systemImage: returned == 0 ? "bell" : "return.left")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
            }
        case let .surface(_, surface, call):
            SurfaceView(key: session, id: surface, call: call)
        case let .work(work):
            // The newest row of a running turn is still being written.
            let live = timeline.state.runningTurn != nil && ix == timeline.rows.count - 1
            WorkRowView(row: work, live: live, folds: $folds, marker: marker)
        }
    }

    /// What began a turn the daemon began itself, as the desktop says it
    /// (rho-ui's `wake_line`, which names one returning agent; the core
    /// doesn't give its name).
    private func wakeText(_ returned: UInt32) -> String {
        switch returned {
        case 0: "Rho continued on its own"
        case 1: "An agent returned"
        default: "\(returned) agents returned"
        }
    }
}

/// A running turn's header: how long it has run, ticking each second, and
/// what holds it up, if anything does.
private struct WorkingHeader: View {
    let turn: RunningTurn
    let clock: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = clock ?? context.date
            let working = "Working for \(runningText(elapsed: max(0, now.timeIntervalSince(turn.since))))"
            TurnHeader(label: turn.delay.map { "\(working) · \(delayText($0, now: now))" } ?? working)
        }
    }
}

/// A turn's header, under its prompt, with a rule to its right: how long
/// it has worked, and once it finishes, whether its working shows.
private struct TurnHeader: View {
    let label: String
    /// Nil while the turn runs, when its working doesn't fold.
    var open: Bool?

    var body: some View {
        HStack {
            Text(label)
                .monospacedDigit()
                .layoutPriority(1)
            if let open { Chevron(open: open) }
            VStack { Divider() }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// A label between two rules, across the transcript, as the desktop draws
/// a compaction and a handoff.
struct Divided<Label: View>: View {
    var style = AnyShapeStyle(.secondary)
    @ViewBuilder let label: Label

    var body: some View {
        HStack {
            VStack { Divider() }
            label
                .multilineTextAlignment(.center)
                .layoutPriority(1)
            VStack { Divider() }
        }
        .font(.footnote)
        .foregroundStyle(style)
        .frame(minHeight: Control.hitArea.points)
    }
}

/// A notice, or a card rho sent, such as a session's report to its starter,
/// as the desktop's rail draws it (rho-ui `rail.rs`): a row for each event
/// it tells of, its dot and its words, which a tap opens its body under, in
/// Markdown.
struct NoticeView: View {
    let lines: [NoticeLine]
    let detail: String?
    @Binding var open: Bool
    @ScaledLayout private var layout

    var body: some View {
        if let detail {
            VStack(alignment: .leading, spacing: layout[Space.part]) {
                FoldButton(open: $open) { rows(chevron: true) }
                if open {
                    RailDetail(identifier: "notice-detail") {
                        Markdown(text: detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } else if !lines.isEmpty {
            rows(chevron: false)
                .frame(minHeight: Control.hitArea.points)
        }
    }

    private func rows(chevron: Bool) -> some View {
        VStack(alignment: .leading, spacing: layout[Row.detail]) {
            ForEach(lines.indices, id: \.self) { n in
                let line = lines[n]
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: line.dot.symbol)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(line.dot.color)
                        .accessibilityHidden(true)
                    let preview = line.isProcess && chevron && !open
                    let title = preview ? line.text.split(whereSeparator: \.isNewline).joined(separator: " ") : line.text
                    Text(title)
                        .lineLimit(preview ? 1 : nil)
                        .truncationMode(.tail)
                        .foregroundStyle(line.urgency == .needsYou ? .primary : .secondary)
                    if chevron && n == 0 { Chevron(open: open) }
                }
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension NoticeLine {
    /// Its dot, as the desktop's `Dot::of` draws it: filled when someone
    /// must act, a ring for news; in the event's tone where its urgency
    /// leaves room for one.
    var dot: (symbol: String, color: Color) {
        Self.dot(urgency: urgency, tone: tone)
    }

    /// The dot `urgency` and `tone` draw, as the desktop's `Dot::of`.
    static func dot(urgency: Urgency, tone: NoticeTone) -> (symbol: String, color: Color) {
        switch (urgency, tone) {
        case (.needsYou, .error): ("circle.fill", .rhoDanger)
        case (.needsYou, _): ("circle.fill", .rhoBlue)
        case (.notable, .success): ("circle", .rhoSuccess)
        case (.notable, .warning): ("circle", .rhoWarning)
        case (.notable, .error): ("circle", .rhoDanger)
        case (.notable, .accent): ("circle", .rhoBlue)
        case (.notable, .neutral), (.routine, _): ("circle", Color(uiColor: .tertiaryLabel))
        }
    }
}

/// The line under the last row: how the last turn ended, or that it
/// waits on you. A running turn's header says it runs.
private struct TurnLine: View {
    let state: TurnState
    let showingInput: Bool

    var body: some View {
        switch state {
        case .needsYou where showingInput:
            EmptyView()
        case .needsYou:
            Label("Needs you", systemImage: "exclamationmark.circle")
                .font(.subheadline)
                .foregroundStyle(Color.rhoWarning)
        case .cancelled:
            Label("Stopped", systemImage: "stop.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case let .failed(message), let .notRestored(message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(Color.rhoDanger)
        case .idle, .running:
            EmptyView()
        }
    }
}
