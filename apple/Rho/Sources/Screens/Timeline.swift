import Foundation
import RhoMobileCore

// What the screens read of the core's timeline records (`SessionTimeline`
// and its rows, from rho-mobile-core's `timeline.rs`), and how the store
// applies the core's changes to them.

/// Keep earlier pages separate from the live tail. While SwiftUI holds the
/// previous value, a streaming change then copies only the tail's array.
struct TimelineRows: RandomAccessCollection {
    private var history: [TimelineRow] = []
    private var tail: [TimelineRow]

    init(_ rows: [TimelineRow]) {
        tail = rows
    }

    var startIndex: Int { 0 }
    var endIndex: Int { history.count + tail.count }

    subscript(index: Int) -> TimelineRow {
        index < history.count ? history[index] : tail[index - history.count]
    }

    mutating func prepend(_ page: TimelinePage) {
        let replaced = Int(page.replaces)
        if replaced > history.count { tail.removeFirst(replaced - history.count) }
        history.replaceSubrange(0 ..< Swift.min(replaced, history.count), with: page.rows)
    }

    mutating func replaceTail(from index: Int, with rows: [TimelineRow]) {
        if index < history.count {
            history.removeSubrange(index...)
            tail = rows
        } else {
            tail.replaceSubrange((index - history.count)..., with: rows)
        }
    }
}

struct LoadedTimeline {
    var rows: TimelineRows
    var turns: [Turn]
    var inputs: [InputPrompt]
    var state: TurnState
    var composing: Composing
    var earlier: UInt64?
    /// The bot chat, when this session is one.
    var botChat: BotChat?

    init(_ timeline: SessionTimeline) {
        rows = TimelineRows(timeline.rows)
        turns = timeline.turns
        inputs = timeline.inputs
        state = timeline.state
        composing = timeline.composing
        earlier = timeline.earlier
        botChat = timeline.botChat
    }

    /// The rows before the first turn's prompt, which no turn holds.
    var preamble: Range<Int> {
        0 ..< (turns.first.map { Int($0.rows.start) } ?? rows.count)
    }

    /// A joined run replaces the old first row instead of shifting it.
    /// Only positions move. Entry IDs and the folds keyed by them stay put.
    mutating func prepend(_ page: TimelinePage) {
        let shift = UInt32(page.rows.count) - page.replaces
        rows.prepend(page)
        for i in turns.indices {
            turns[i].rows.start += shift
            turns[i].rows.end += shift
            turns[i].working?.start += shift
            turns[i].working?.end += shift
            for j in turns[i].pinned.indices { turns[i].pinned[j] += shift }
        }
        turns.insert(contentsOf: page.turns, at: 0)
        state = page.state
        earlier = page.earlier
        botChat = page.botChat
    }

    /// Applies a `ClientEvent.timelineChanged`: the rows and turns from
    /// where it starts on are its own now. False, changing nothing, for one
    /// that starts past the end, as after a change that was missed: the
    /// core sends them in order, each within what came before.
    mutating func apply(_ change: TimelineChange) -> Bool {
        let (rowsFrom, turnsFrom) = (Int(change.rowsFrom), Int(change.turnsFrom))
        guard rowsFrom <= rows.count, turnsFrom <= turns.count else {
            assertionFailure("a timeline change was missed")
            return false
        }
        rows.replaceTail(from: rowsFrom, with: change.rows)
        turns.replaceSubrange(turnsFrom..., with: change.turns)
        botChat = change.botChat
        return true
    }

    /// What folds `turn`'s working: keyed by its prompt's entry.
    func fold(of turn: Turn) -> Fold {
        .turn(rows[Int(turn.rows.start)].entry)
    }
}

extension TurnState {
    /// The turn that runs, waiting on a person or not.
    var runningTurn: RunningTurn? {
        switch self {
        case let .running(turn), let .needsYou(turn): turn
        case .idle, .cancelled, .failed, .notRestored: nil
        }
    }
}

extension RowSpan {
    var indices: Range<Int> { Int(start) ..< Int(end) }
}

extension TimelineRow {
    /// The entry it starts at, which a fold keys on: it stays as rows
    /// stream in and older ones change.
    var entry: UInt32 {
        switch self {
        case let .user(entry, _, _, _), let .agent(entry, _), let .notice(entry, _, _), let .compaction(entry, _, _),
             let .child(entry, _), let .wake(entry, _, _), let .surface(entry, _, _):
            entry
        case let .handoff(handoff): handoff.entry
        case let .work(work): work.entry
        }
    }
}

extension WorkStep {
    /// The entry it is.
    var entry: UInt32 {
        switch self {
        case let .thought(entry, _, _): entry
        case let .tool(tool): tool.entry
        }
    }

    /// The step in one line.
    var line: String {
        switch self {
        case let .thought(_, line, _): line
        case let .tool(tool): tool.line
        }
    }

    var isThought: Bool {
        if case .thought = self { true } else { false }
    }

    /// Whether it opens to anything: a thought to its text, a call as
    /// rho-ui-core's `has_details` says.
    var hasDetails: Bool {
        switch self {
        case let .thought(_, _, text): !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case let .tool(tool): tool.hasDetails
        }
    }
}

/// What holds a running turn up, in the desktop's words (rho-ui's
/// `work.rs`, `delay_text`): "waiting for a slot", "compacting the
/// context", "rate limited, retrying in 12s", "retrying" once the wait is
/// over.
// rho-ui-core: `delay_text`, which the desktop and the phone both word.
func delayText(_ delay: TurnDelay, now: Date) -> String {
    let reason: RetryReason
    let until: Date?
    switch delay {
    case .queued: return "waiting for a slot"
    case .compacting: return "compacting the context"
    case let .retrying(why, at):
        reason = why
        until = at
    }
    let why: String? = switch reason {
    case .rateLimit: "rate limited"
    case .providerError: "provider error"
    case .invalidResponse: "bad response"
    case .contextOverflow: "context full"
    case .requestFailed: "request failed"
    case .other: nil
    }
    // Rounded up, so the count reaches 1s, not 0s, before the retry.
    let left = until.map { $0.timeIntervalSince(now).rounded(.up) }.flatMap { $0 > 0 ? $0 : nil }
    let retrying = left.map { "retrying in \(runningText(elapsed: $0))" } ?? "retrying"
    return why.map { "\($0), \(retrying)" } ?? retrying
}
