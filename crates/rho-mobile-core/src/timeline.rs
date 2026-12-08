//! A session's transcript as rho-ui-core's `Timeline` groups it, as
//! records the app draws as rho-ui's desktop draws it: a row per message,
//! one row per run of tool calls and thoughts between them, and turns,
//! each a prompt and what the agent did with it, whose working folds once
//! the turn ends behind "Worked for 39s". `transcript.rs` keeps the
//! timeline and makes these.
//!
//! Rows and steps carry the index of the entry they start at, which stays
//! as entries arrive and older ones change: a fold the app keeps is keyed
//! by it.

use std::{
    ops::Range,
    time::{Duration, SystemTime},
};

use rho_ui_core::{
    presentation, summary, worst_ending, Entry, Lead, OutputKind, RetryReason, Row, Step, Summary,
    ToolBody as CardBody, ToolCall, ToolContent, ToolFact, ToolKind, ToolStatus,
};

use crate::{
    image::{self, ImageRef},
    snapshot::InputPrompt,
};

/// A session's rows, its turns, what it asks a person, and how its turn
/// stands.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SessionTimeline {
    /// Every row, in order: rho-ui-core's `Timeline::rows`.
    pub rows: Vec<TimelineRow>,
    /// Each turn, oldest first: `Timeline::turns`. The rows before the
    /// first turn's prompt belong to none.
    pub turns: Vec<Turn>,
    /// What it waits on a person for, oldest first.
    pub inputs: Vec<InputPrompt>,
    /// Its turn's state, with the turn that runs, if one does.
    pub state: TurnState,
}

/// Where a tool call is in its life.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ToolState {
    /// Not started, as while it waits for an approval.
    Pending,
    /// Running.
    Running,
    /// Finished well.
    Done,
    /// Failed.
    Failed,
    /// Stopped before it finished.
    Cancelled,
}

impl ToolState {
    fn of(status: ToolStatus) -> Self {
        match status {
            ToolStatus::Pending => Self::Pending,
            ToolStatus::Running => Self::Running,
            ToolStatus::Done => Self::Done,
            ToolStatus::Failed => Self::Failed,
            ToolStatus::Cancelled => Self::Cancelled,
        }
    }
}

/// Whether a session's turn runs, and how the last one ended.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum TurnState {
    /// No turn runs: a prompt starts one.
    Idle,
    /// A turn runs: a message steers it, and Stop ends it.
    Running {
        /// The turn.
        turn: RunningTurn,
    },
    /// The turn waits for a person, such as an approval.
    NeedsYou {
        /// The turn.
        turn: RunningTurn,
    },
    /// Someone stopped the last turn.
    Cancelled,
    /// The last turn failed.
    Failed {
        /// Why, as the daemon says.
        message: String,
    },
    /// The session's agent lost its conversation: it can only be read.
    NotRestored {
        /// Why, as the daemon says.
        message: String,
    },
}

/// What changed in an attached session's [`SessionTimeline`]: its rows
/// from `rows_from` on, and its turns from `turns_from` on, are these
/// now. The ones before stay as they were, and those after are gone.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct TimelineChange {
    /// The first row that changed, was added, or went.
    pub rows_from: u32,
    /// The rows from `rows_from` on, as they stand.
    pub rows: Vec<TimelineRow>,
    /// The first turn that changed, was added, or went.
    pub turns_from: u32,
    /// The turns from `turns_from` on, as they stand.
    pub turns: Vec<Turn>,
}

/// Rows `start..end`, by index.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct RowSpan {
    /// The first.
    pub start: u32,
    /// One past the last.
    pub end: u32,
}

/// One turn: a prompt, or a turn the daemon began itself, and what the
/// agent did with it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Turn {
    /// Its rows, its prompt first: `Timeline::turn_rows`.
    pub rows: RowSpan,
    /// What folds behind its "Worked for" line once it ends, from the row
    /// after the prompt through its last work row: `Timeline::working`.
    /// None for a turn with no work.
    pub working: Option<RowSpan>,
    /// The rows of `working` that show though it folds, as compactions,
    /// children's cards and surfaces do: those
    /// `Timeline::folds_in_working` keeps out.
    pub pinned: Vec<u32>,
    /// How long it worked, by the daemon's times, once it ended
    /// (`Timeline::worked`): live and replayed alike. None while it runs,
    /// and for a turn the daemon kept no start time for, as one from
    /// before it timed its events, which says "Worked" without a time.
    pub took: Option<Duration>,
}

/// The turn that runs.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct RunningTurn {
    /// Its index in [`SessionTimeline::turns`]; None while it has no row
    /// yet, as before the daemon echoes its prompt, or when its prompt is
    /// older than the rows the daemon replayed.
    pub index: Option<u32>,
    /// When it began, as the app saw, or as the attach said for one under
    /// way when the app attached: "Working for" counts from it.
    pub since: SystemTime,
    /// What holds it up, if anything does.
    pub delay: Option<TurnDelay>,
}

/// What holds up a running turn, as the daemon says: rho-ui-core's
/// `Delay`.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum TurnDelay {
    /// The turn waits for a slot in the daemon's agent budget, before it
    /// starts or, once rho takes slots back, mid-turn.
    Queued,
    /// The turn compacts the context.
    Compacting,
    /// The turn waits to ask the provider again.
    Retrying {
        /// Why the request goes again.
        reason: RetryReason,
        /// When it goes, if the provider said.
        until: Option<SystemTime>,
    },
}

/// One row: a message, or a run of work between messages.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum TimelineRow {
    /// A prompt, or a steer, which opens a turn.
    User {
        /// The entry it is.
        entry: u32,
        /// The message, as Markdown.
        text: String,
        /// The images attached to it, in order.
        images: Vec<ImageRef>,
    },
    /// A reply, as Markdown.
    Agent {
        /// The entry it is.
        entry: u32,
        /// The reply as streamed so far.
        text: String,
    },
    /// A notice from the agent, as plain text.
    Notice {
        /// The entry it is.
        entry: u32,
        /// What it says.
        title: String,
        /// More about it.
        description: Option<String>,
    },
    /// The model's context was compacted: what came before reaches the
    /// model only as a summary.
    Compaction {
        /// The entry it is.
        entry: u32,
        /// How many messages the context held before.
        before: u64,
        /// How many it holds after.
        after: u64,
    },
    /// A child a call started, a subagent or a session, shown as its card.
    Child {
        /// The entry it is.
        entry: u32,
        /// What titles it: its run, or the call that started it, in one
        /// line.
        label: String,
    },
    /// The daemon began a turn of its own, as to give the model background
    /// work's result or a subagent's: it opens that turn, as a prompt
    /// opens one.
    Wake {
        /// The entry it is.
        entry: u32,
        /// How many subagents' results began it.
        returned: u32,
    },
    /// A surface a `ui` call showed, which only the desktop draws.
    Surface {
        /// The entry it is.
        entry: u32,
    },
    /// Consecutive tool calls and thoughts.
    Work(WorkRow),
}

/// A run of tool calls and thoughts, which shows as one line.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct WorkRow {
    /// The entry it starts at.
    pub entry: u32,
    /// Its steps, in order.
    pub steps: Vec<WorkStep>,
    /// The row in one line: rho-ui-core's `summary`.
    pub summary: Summary,
    /// How its worst-ended call ended, if any ended badly:
    /// `worst_ending`.
    pub worst_ending: Option<BadEnding>,
}

/// How a tool call ended badly.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum BadEnding {
    /// It failed.
    Failed,
    /// A cancel of its turn stopped it.
    Cancelled,
}

/// One step of a work row: rho-ui-core's `Step`.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum WorkStep {
    /// The agent's visible reasoning.
    Thought {
        /// The entry it is.
        entry: u32,
        /// Its first line, or "Thinking" while it has none:
        /// `presentation::step_label`.
        line: String,
        /// The whole of it, as Markdown.
        text: String,
    },
    /// A tool call.
    Tool(ToolStep),
}

/// A tool call, as its step shows it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ToolStep {
    /// The entry it is.
    pub entry: u32,
    /// The call in one line, such as `read_file(README.md)` or the command
    /// it runs, cut at a line break: `presentation::step_label`.
    pub line: String,
    /// The whole label, where the line may cut it short, as a command's
    /// often is: `presentation::full_title`.
    pub title: Option<String>,
    /// Its icon: `Lead::of`.
    pub lead: Lead,
    /// Where it is in its life.
    pub status: ToolState,
    /// Short facts about it: its card's.
    pub facts: Vec<ToolFact>,
    /// What opens under its line: its card's body, or, for a call without
    /// a card, its text output.
    pub body: ToolBody,
    /// The files it changed, each as a patch.
    pub diffs: Vec<FileDiff>,
    /// The images it returned, in order, as `read_file` returns one it
    /// reads.
    pub images: Vec<ImageRef>,
    /// Output the daemon left out for its size, which the app doesn't
    /// fetch yet. A bridge's daemon leaves none out.
    pub deferred: Vec<DeferredOutput>,
    /// Whether it opens to anything: `presentation::has_details`, or
    /// images, as rho-ui's desktop has it.
    pub has_details: bool,
}

/// What opens under a tool call's line: rho-ui-core's `ToolBody`.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ToolBody {
    /// Nothing.
    None,
    /// Output, verbatim.
    Text {
        /// The output.
        text: String,
    },
    /// Markdown, such as a message from an agent.
    Markdown {
        /// The Markdown.
        text: String,
    },
    /// Source code, such as a script or a file being written.
    Code {
        /// What to highlight it as: a syntax name or file extension, such
        /// as `python` or `rs`.
        language: String,
        /// The code.
        text: String,
    },
    /// What a search found, file by file.
    Search {
        /// Its lines.
        lines: Vec<SearchLine>,
    },
}

/// One line of a search's results: rho-ui-core's `SearchLine`.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SearchLine {
    /// A file the lines after it are in.
    File {
        /// Its path.
        path: String,
    },
    /// A matching line.
    Hit {
        /// Its line number in the file.
        line: u32,
        /// The line, without its indentation.
        text: String,
        /// Where the search's pattern matches `text`.
        matches: Vec<TextRange>,
    },
    /// Anything else rho says, such as `... +4 more in this file`.
    Note {
        /// What it says.
        text: String,
    },
}

/// Part of a text, as UTF-8 byte offsets: `start..end`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct TextRange {
    /// The first byte.
    pub start: u32,
    /// One past the last byte.
    pub end: u32,
}

/// One changed file.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FileDiff {
    /// The file; a moved file's new path.
    pub path: String,
    /// The change, as a patch in git format.
    pub patch: String,
}

/// Output of a tool call the daemon left out for its size.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct DeferredOutput {
    /// What it was.
    pub kind: OutputKind,
    /// Its size.
    pub bytes: u64,
}

/// How long a turn took, as the desktop says it: "850ms", "4.2s", "38s",
/// "1m 20s", "2h 5m".
#[uniffi::export]
pub fn took_text(took: Duration) -> String {
    presentation::took(took)
}

/// How long a running turn has run, in whole seconds so it ticks once a
/// second: "0s", "38s", "1m 20s".
#[uniffi::export]
pub fn running_text(elapsed: Duration) -> String {
    presentation::running(elapsed)
}

// rho-ui-core's types that cross the FFI as themselves, restated for
// UniFFI as `event.rs` says. The docs are rho-ui-core's, word for word.

/// What a tool call does, as rho classes it.
#[uniffi::remote(Enum)]
pub enum ToolKind {
    /// Reads files.
    Read,
    /// Edits, deletes or moves files.
    Edit,
    /// Searches files or code.
    Search,
    /// Runs a command.
    Execute,
    /// Planning the agent shows as a tool call.
    Think,
    /// Fetches something from the web.
    Fetch,
    /// Anything else.
    Other,
}

/// One fact about a tool call.
#[uniffi::remote(Enum)]
pub enum ToolFact {
    /// Lines the call added and removed.
    Changed {
        /// Lines added.
        added: u64,
        /// Lines removed.
        removed: u64,
    },
    /// A short result for the call's line, such as `32 lines`,
    /// `13 matches in 2 files` or `exit 1`.
    Stat(String),
    /// A remark for under the line, such as the command a process runs or
    /// an item of a checklist.
    Note(String),
    /// What went wrong.
    Error(String),
}

/// A kind of action a [`Summary`] names.
#[uniffi::remote(Enum)]
pub enum Lead {
    /// Working with other sessions: calls that name the session they acted
    /// on ([`ToolCall::session`]), counted by session.
    Sessions,
    /// Tool calls of a kind, counted by call; reads by the file each names,
    /// a read that names none as a file of its own.
    Tool(ToolKind),
}

/// A finished work row in one line.
#[uniffi::remote(Record)]
pub struct Summary {
    /// As T3 Code words it: "Ran 3 commands and read 2 files".
    pub text: String,
    /// The first kind of action named, for an icon; `None` for thoughts.
    pub lead: Option<Lead>,
}

/// What a [`Deferred`](rho_ui_core::Deferred) item was.
#[uniffi::remote(Enum)]
pub enum OutputKind {
    /// Output text, such as a command's.
    Text,
    /// An image the tool produced.
    Image,
    /// A file change.
    Diff,
}

/// Why a turn asks the provider again.
#[uniffi::remote(Enum)]
pub enum RetryReason {
    /// The provider limited the rate of requests.
    RateLimit,
    /// A failure that may pass, such as a server error.
    ProviderError,
    /// The provider's response was malformed.
    InvalidResponse,
    /// The request overflowed the model's context.
    ContextOverflow,
    /// One request failed and goes again.
    RequestFailed,
    /// A reason a newer daemon sends.
    Other,
}

impl TimelineRow {
    pub(crate) fn of(row: &Row, entries: &[Entry]) -> Self {
        match row {
            Row::Message(ix) => Self::message(*ix, entries.get(*ix)),
            Row::Work(run) => Self::Work(WorkRow::of(
                run.start,
                entries.get(run.clone()).unwrap_or_default(),
            )),
        }
    }

    /// The row of message `entry`, entry `ix`. A row built before the
    /// session's entries were rewound, as for a replay, may outlive its
    /// entry until the replay catches up: it shows as an empty notice.
    fn message(ix: usize, entry: Option<&Entry>) -> Self {
        let at = index(ix);
        match entry {
            Some(Entry::User(message)) => Self::User {
                entry: at,
                text: message.text().to_owned(),
                images: image::attached(ix, message),
            },
            Some(Entry::Agent(message)) => Self::Agent {
                entry: at,
                text: message.text().to_owned(),
            },
            Some(Entry::Notice(notice)) => Self::Notice {
                entry: at,
                title: notice.title().to_owned(),
                description: notice.description().map(str::to_owned),
            },
            Some(Entry::Compaction(compaction)) => Self::Compaction {
                entry: at,
                before: compaction.before.messages,
                after: compaction.after.messages,
            },
            Some(Entry::Child(child)) => Self::Child {
                entry: at,
                label: child.label().to_owned(),
            },
            Some(Entry::Wake(wake)) => Self::Wake {
                entry: at,
                returned: index(wake.returned()),
            },
            Some(Entry::Surface(_)) => Self::Surface { entry: at },
            // `Timeline` puts every step in a work row.
            Some(step @ (Entry::Thought(_) | Entry::Tool(_))) => {
                Self::Work(WorkRow::of(ix, std::slice::from_ref(step)))
            }
            None => Self::Notice {
                entry: at,
                title: String::new(),
                description: None,
            },
        }
    }
}

impl WorkRow {
    /// The row of `run`, the entries from `start` on.
    fn of(start: usize, run: &[Entry]) -> Self {
        Self {
            entry: index(start),
            steps: run
                .iter()
                .enumerate()
                .filter_map(|(offset, entry)| Some(WorkStep::of(start + offset, entry.as_step()?)))
                .collect(),
            summary: summary(run),
            worst_ending: worst_ending(run).and_then(|status| match status {
                ToolStatus::Failed => Some(BadEnding::Failed),
                ToolStatus::Cancelled => Some(BadEnding::Cancelled),
                ToolStatus::Pending | ToolStatus::Running | ToolStatus::Done => None,
            }),
        }
    }
}

impl WorkStep {
    fn of(ix: usize, step: Step<'_>) -> Self {
        let line = presentation::step_label(step);
        match step {
            Step::Thought(thought) => Self::Thought {
                entry: index(ix),
                line,
                text: thought.text().to_owned(),
            },
            Step::Tool(tool) => Self::Tool(ToolStep::of(ix, line, tool)),
        }
    }
}

impl ToolStep {
    fn of(ix: usize, line: String, tool: &ToolCall) -> Self {
        // A call without a card shows its text output, as the model read
        // it.
        let body = tool
            .card()
            .map_or_else(|| ToolBody::output(tool), |card| ToolBody::of(card.body()));
        let images = image::returned(ix, tool);
        Self {
            entry: index(ix),
            line,
            title: presentation::full_title(tool).map(str::to_owned),
            lead: Lead::of(tool),
            status: ToolState::of(tool.status()),
            facts: tool
                .card()
                .map_or_else(Vec::new, |card| card.facts().to_vec()),
            body,
            diffs: tool
                .content()
                .iter()
                .filter_map(|content| match content {
                    ToolContent::Diff { path, patch } => Some(FileDiff {
                        path: path.display().to_string(),
                        patch: patch.clone(),
                    }),
                    _ => None,
                })
                .collect(),
            deferred: presentation::shown_deferred(tool)
                .map(|deferred| DeferredOutput {
                    kind: deferred.kind(),
                    bytes: deferred.bytes(),
                })
                .collect(),
            // rho-ui-core: `has_details` counting a call's images, which
            // rho-ui's desktop adds itself (`work.rs`).
            has_details: presentation::has_details(tool) || !images.is_empty(),
            images,
        }
    }
}

impl ToolBody {
    /// The text output a call without a card shows, joined.
    fn output(tool: &ToolCall) -> Self {
        let texts: Vec<&str> = presentation::shown_texts(tool).collect();
        if texts.is_empty() {
            Self::None
        } else {
            Self::Text {
                text: texts.join("\n"),
            }
        }
    }

    fn of(body: &CardBody) -> Self {
        match body {
            CardBody::None => Self::None,
            CardBody::Text(text) => Self::Text { text: text.clone() },
            CardBody::Markdown(text) => Self::Markdown { text: text.clone() },
            CardBody::Code { language, text } => Self::Code {
                language: language.clone(),
                text: text.clone(),
            },
            CardBody::Search(lines) => Self::Search {
                lines: lines.iter().map(SearchLine::of).collect(),
            },
        }
    }
}

impl SearchLine {
    fn of(line: &rho_ui_core::SearchLine) -> Self {
        use rho_ui_core::SearchLine as Line;
        match line {
            Line::File(path) => Self::File { path: path.clone() },
            Line::Hit {
                line,
                text,
                matches,
            } => Self::Hit {
                line: *line,
                text: text.clone(),
                matches: matches
                    .iter()
                    .map(|range| TextRange {
                        start: index(range.start),
                        end: index(range.end),
                    })
                    .collect(),
            },
            Line::Note(text) => Self::Note { text: text.clone() },
        }
    }
}

/// `range` of rows.
pub(crate) fn span(range: Range<usize>) -> RowSpan {
    RowSpan {
        start: index(range.start),
        end: index(range.end),
    }
}

/// An index or count for the app, which a session never outgrows.
pub(crate) fn index(n: usize) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}
