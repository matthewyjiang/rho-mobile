import RhoMobileCore

// A session's transcript as rho-ui-core's `Timeline` groups it, which
// rho-mobile-core doesn't expose yet: M5 replaces the flat `Transcript`
// with these, as UniFFI records, and these mirrors go. Every field is
// something rho-ui-core works out (`timeline.rs`, `tool_card.rs`), so the
// app draws them and decides nothing.

/// A session's rows, its turns, what it asks you, and how its turn stands.
struct SessionTimeline {
    /// Every row, in order: `Timeline::rows`.
    var rows: [TimelineRow]
    /// Each turn, oldest first: `Timeline::turns`.
    var turns: [Turn]
    var inputs: [InputPrompt]
    var state: TurnState
    /// When the running turn began, in Unix seconds, as the session's
    /// attach or the turn's start says: what "Working for" counts from.
    var since: Int64?

    /// The rows before the first prompt, which no turn holds.
    var preamble: RowSpan {
        RowSpan(start: 0, end: turns.first?.rows.start ?? UInt32(rows.count))
    }

    /// Whether the turn runs: then the newest turn is still being written.
    var running: Bool {
        switch state {
        case .running, .needsYou: true
        default: false
        }
    }
}

/// Rows `start..<end`, by index.
struct RowSpan: Hashable {
    var start: UInt32
    var end: UInt32

    var indices: Range<Int> { Int(start) ..< Int(end) }
}

/// One turn: a prompt and what the agent did with it.
struct Turn {
    /// Its rows, its prompt first: `Timeline::turn_rows`.
    var rows: RowSpan
    /// What folds once it finishes, from the row after the prompt through
    /// its last work row: `Timeline::working`. None for a turn with no work.
    var working: RowSpan?
}

/// One row: a message, or a run of work between messages.
enum TimelineRow {
    /// A prompt, or a steer. Its message ID keys the turn's time.
    case user(id: String, text: String)
    /// A reply, as Markdown.
    case agent(text: String)
    /// Anything else, as plain text: a notice, a compaction, a child
    /// session's card.
    case plain(text: String)
    /// Consecutive tool calls and thoughts.
    case work(WorkRow)
}

/// A run of tool calls and thoughts, which shows as one line.
struct WorkRow {
    var steps: [WorkStep]
    /// The row in one line: `summary(entries)`.
    var summary: WorkSummary
    /// How its worst-ended call ended, if any ended badly: `worst_ending`.
    var worstEnding: ToolState?
}

/// "Ran 3 commands and read 2 files": rho-ui-core's `Summary`.
struct WorkSummary {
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
enum WorkStep {
    /// The agent's visible reasoning, and its line: `thought_line(text)`.
    case thought(line: String, text: String)
    case tool(ToolStep)
}

/// A tool call, as its card shows it.
struct ToolStep {
    /// The call in one line, such as `read_file(README.md)` or the command
    /// it runs: `ToolCall::label`.
    var label: String
    var kind: ToolKind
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
    case stat(String)
    /// A remark for under the line.
    case note(String)
    /// What went wrong.
    case error(String)
}

/// What opens under a tool call's line: rho-ui-core's `ToolBody`.
enum ToolBody {
    case none
    /// Output, verbatim.
    case text(String)
    case markdown(String)
    case code(language: String, text: String)
    /// What a search found, file by file.
    case search([SearchLine])
}

/// One line of a search's results: rho-ui-core's `SearchLine`.
enum SearchLine: Hashable {
    case file(String)
    case hit(line: UInt32, text: String)
    case note(String)
}

/// One changed file, as a patch in git format.
struct FileDiff: Hashable {
    var path: String
    var patch: String
}
