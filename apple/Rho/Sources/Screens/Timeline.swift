import RhoMobileCore

// A session's transcript as rho-ui-core's `Timeline` groups it, which
// rho-mobile-core doesn't expose yet: M5 replaces the flat `Transcript`
// with these, as UniFFI records, and these mirrors go. Every field is
// something rho-ui (or, once moved there, rho-ui-core) works out. What the
// screens still repeat from rho-ui's desktop crate, for rho-ui-core to take
// over: `has_details` (WorkRowView), `folds_in_working` (`.pinned`, here
// a row kind), `time::took` (TranscriptView) and the turn timing in
// `transcript.rs`.

/// A session's rows, its turns, what it asks you, and how its turn stands.
struct SessionTimeline: Hashable {
    /// Every row, in order: `Timeline::rows`.
    var rows: [TimelineRow]
    /// Each turn, oldest first: `Timeline::turns`.
    var turns: [Turn]
    var inputs: [InputPrompt]
    var state: TurnState
    /// The turn that runs now: set exactly while `state` is `.running` or
    /// `.needsYou`, and then it is the last turn.
    var running: RunningTurn?

    static let empty = SessionTimeline(rows: [], turns: [], inputs: [], state: .idle, running: nil)

    /// The rows before the first prompt, which no turn holds.
    var preamble: RowSpan {
        RowSpan(start: 0, end: turns.first?.rows.start ?? UInt32(rows.count))
    }
}

/// The turn that runs, and since when: what "Working for" counts from, as
/// the session's attach or the turn's start says.
struct RunningTurn: Hashable {
    /// Its index in `SessionTimeline.turns`.
    var turn: UInt32
    /// Unix seconds.
    var since: Int64
}

/// Rows `start..<end`, by index.
struct RowSpan: Hashable {
    var start: UInt32
    var end: UInt32

    var indices: Range<Int> { Int(start) ..< Int(end) }
}

/// One turn: a prompt and what the agent did with it.
struct Turn: Hashable {
    /// Its rows, its prompt first: `Timeline::turn_rows`.
    var rows: RowSpan
    /// What folds once it finishes, from the row after the prompt through
    /// its last work row: `Timeline::working`. None for a turn with no
    /// work. A pinned row in it stays out of the fold.
    var working: RowSpan?
}

/// One row: a message, or a run of work between messages.
enum TimelineRow: Hashable {
    /// A prompt, or a steer. Its message ID keys the turn's time.
    case user(id: String, text: String)
    /// A reply, as Markdown.
    case agent(text: String)
    /// A notice, as plain text.
    case plain(text: String)
    /// A compaction or a child session's card, as plain text: it shows
    /// even where its turn's working folds, as the desktop's does
    /// (rho-ui's `folds_in_working`).
    case pinned(text: String)
    /// Consecutive tool calls and thoughts.
    case work(WorkRow)
}

/// A run of tool calls and thoughts, which shows as one line.
struct WorkRow: Hashable {
    var steps: [WorkStep]
    /// The row in one line: `summary(entries)`.
    var summary: WorkSummary
    /// How its worst-ended call ended, if any ended badly: `worst_ending`.
    var worstEnding: BadEnding?
}

/// How a tool call ended badly.
enum BadEnding: Hashable {
    case failed
    /// A cancel of its turn stopped it.
    case cancelled
}

/// "Ran 3 commands and read 2 files": rho-ui-core's `Summary`.
struct WorkSummary: Hashable {
    var text: String
    /// The first kind of action it names, for its icon; nil for thoughts.
    var lead: WorkLead?
}

/// A kind of action: rho-ui-core's `Lead`.
enum WorkLead: Hashable {
    /// Working with other sessions.
    case sessions
    case tool(ToolKind)
}

/// What a tool call does, as rho classes it: rho-ui-core's `ToolKind`.
enum ToolKind: Hashable {
    case read, edit, search, execute, think, fetch, other
}

/// One step of a work row: rho-ui-core's `Step`.
enum WorkStep: Hashable {
    /// The agent's visible reasoning: its line (`thought_line`, or
    /// "Thinking" while it has none) and its whole text.
    case thought(line: String, text: String)
    case tool(ToolStep)
}

/// A tool call, as its card shows it.
struct ToolStep: Hashable {
    /// The call in one line, such as `read_file(README.md)` or the command
    /// it runs, cut at a line break: rho-ui's `step_label`.
    var line: String
    /// The whole label, where the line may cut it short, as a command's
    /// often is: rho-ui's `full_title`.
    var title: String?
    /// Its icon: `Lead::of(tool)`.
    var lead: WorkLead
    var status: ToolState
    /// `ToolCard::facts`.
    var facts: [ToolFact]
    /// What opens under its line: `ToolCard::body`.
    var body: ToolBody
    /// The files it changed, each as a patch: its `ToolContent::Diff`s.
    var diffs: [FileDiff]
}

/// One fact about a tool call: rho-ui-core's `ToolFact`.
enum ToolFact: Hashable {
    /// Lines added and removed.
    case changed(added: UInt64, removed: UInt64)
    /// A short result for the line, such as `32 lines` or `exit 1`.
    case stat(text: String)
    /// A remark for under the line.
    case note(text: String)
    /// What went wrong.
    case error(text: String)
}

/// What opens under a tool call's line: rho-ui-core's `ToolBody`.
enum ToolBody: Hashable {
    case none
    /// Output, verbatim.
    case text(text: String)
    case markdown(text: String)
    case code(language: String, text: String)
    /// What a search found, file by file.
    case search(lines: [SearchLine])
}

/// One line of a search's results: rho-ui-core's `SearchLine`.
enum SearchLine: Hashable {
    case file(path: String)
    case hit(line: UInt32, text: String)
    case note(text: String)
}

/// One changed file, as a patch in git format.
struct FileDiff: Hashable {
    var path: String
    var patch: String
}
