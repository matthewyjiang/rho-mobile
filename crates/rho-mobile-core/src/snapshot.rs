//! Plain owned copies of what rho-ui-core's `Session` holds, for the app to
//! show: a transcript's entries, the requests it waits on a person for, and
//! its turn's state. Each maps to a record or an enum of records across the
//! FFI.

use rho_ui_core::{ChoiceKind, Entry, Form, InputChoice, InputRequest, RunState, ToolContent};

/// One row of a session's transcript.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum TranscriptEntry {
    /// What the user sent, as Markdown.
    User {
        /// The message.
        text: String,
    },
    /// The agent's reply, as Markdown.
    Agent {
        /// The reply as streamed so far.
        text: String,
    },
    /// The agent's visible reasoning.
    Thought {
        /// The reasoning as streamed so far.
        text: String,
    },
    /// A tool call, in one line, with its output folded under it.
    Tool {
        /// The call in one line, such as the command it runs.
        line: String,
        /// Where the call is in its life.
        status: ToolState,
        /// What it output, as text, joined: command output, patches, and a
        /// placeholder for an image or output the daemon left out.
        output: String,
    },
    /// Anything else, as plain text: a notice, a card, a compaction, a
    /// child session's card. Empty for what has no text here, such as a
    /// surface only the desktop draws.
    Plain {
        /// The text.
        text: String,
    },
}

impl TranscriptEntry {
    pub(crate) fn of(entry: &Entry) -> Self {
        match entry {
            Entry::User(message) => Self::User {
                text: message.text().to_owned(),
            },
            Entry::Agent(message) => Self::Agent {
                text: message.text().to_owned(),
            },
            Entry::Thought(message) => Self::Thought {
                text: message.text().to_owned(),
            },
            Entry::Tool(call) => Self::Tool {
                line: call.label().to_owned(),
                status: ToolState::of(call.status()),
                output: fold(call.content()),
            },
            Entry::Notice(notice) => Self::Plain {
                text: match notice.description() {
                    Some(description) => format!("{}\n{description}", notice.title()),
                    None => notice.title().to_owned(),
                },
            },
            Entry::Compaction(compaction) => Self::Plain {
                text: format!(
                    "Context compacted: {} → {} messages",
                    compaction.before.messages, compaction.after.messages
                ),
            },
            Entry::Child(child) => Self::Plain {
                text: child.label().to_owned(),
            },
            Entry::Surface(_) | Entry::Wake(_) => Self::Plain {
                text: String::new(),
            },
        }
    }
}

/// A tool call's output as one text.
fn fold(content: &[ToolContent]) -> String {
    let parts: Vec<String> = content
        .iter()
        .map(|part| match part {
            ToolContent::Text(text) => text.clone(),
            ToolContent::Diff { patch, .. } => patch.clone(),
            ToolContent::Image(_) => "[image]".to_owned(),
            ToolContent::Deferred(deferred) => format!("[{} bytes]", deferred.bytes()),
        })
        .collect();
    parts.join("\n")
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
    fn of(status: rho_ui_core::ToolStatus) -> Self {
        use rho_ui_core::ToolStatus;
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
    Running,
    /// The turn waits for a person, such as an approval.
    NeedsYou,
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

impl TurnState {
    pub(crate) fn of(state: &RunState) -> Self {
        match state {
            RunState::Idle => Self::Idle,
            RunState::Running => Self::Running,
            RunState::NeedsAction => Self::NeedsYou,
            RunState::Cancelled => Self::Cancelled,
            RunState::Failed(message) => Self::Failed {
                message: message.clone(),
            },
            RunState::NotRestored(message) => Self::NotRestored {
                message: message.clone(),
            },
        }
    }
}

/// What a session's turn asks a person.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct InputPrompt {
    /// The daemon's own id for it (rho-ui-core's `InputId::as_u64`), which
    /// names it in [`crate::Client::answer`], and to every client alike.
    /// Unique within its session only while the daemon has the session
    /// loaded: after the daemon loads it again, as after a restart, a new
    /// request may take the same id. So nothing should keep one longer, and
    /// an answer from a prompt shown before a [`crate::ClientEvent::TranscriptReplaced`]
    /// may reach another request.
    pub id: u64,
    /// The question, such as "Run `cargo test`?".
    pub title: String,
    /// More detail, such as why rho asks, or the plan.
    pub description: Option<String>,
    /// How to answer it.
    pub form: InputForm,
    /// Whether it waits on a person, rather than on the session that
    /// started this one.
    pub for_person: bool,
}

impl InputPrompt {
    pub(crate) fn of(request: &InputRequest) -> Self {
        Self {
            id: request.id().as_u64(),
            title: request.title().to_owned(),
            description: request.description().map(str::to_owned),
            form: InputForm::of(request.form()),
            for_person: request.for_person(),
        }
    }
}

/// How an [`InputPrompt`] is answered.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum InputForm {
    /// One of `choices`, such as Allow once, Allow for this session or
    /// Deny; some carry the text typed in the box.
    Choices {
        /// The answers on offer, the default first.
        choices: Vec<InputOption>,
        /// What the text box asks for, if the request has one.
        text_hint: Option<String>,
    },
    /// A questionnaire, answered together, or declined.
    Questions {
        /// Why the agent asks, in Markdown.
        reason: Option<String>,
        /// The questions.
        questions: Vec<QuestionPrompt>,
    },
    /// A secret an MCP server reads, typed masked, or declined.
    Secret {
        /// The variable or header the server reads it as.
        name: String,
        /// Why the agent asks, in Markdown.
        reason: Option<String>,
    },
    /// Nothing this app can answer: it is answered on the desktop.
    Unsupported,
}

impl InputForm {
    fn of(form: &Form) -> Self {
        match form {
            Form::Choices { choices, text } => Self::Choices {
                choices: choices.iter().map(InputOption::of).collect(),
                text_hint: text.as_ref().map(|text| text.hint.to_owned()),
            },
            Form::Questions(questions) => Self::Questions {
                reason: questions.reason.clone(),
                questions: questions.questions.iter().map(QuestionPrompt::of).collect(),
            },
            Form::Secret { name, reason, .. } => Self::Secret {
                name: name.clone(),
                reason: reason.clone(),
            },
            Form::Unsupported => Self::Unsupported,
        }
    }
}

/// One answer an [`InputForm::Choices`] offers.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct InputOption {
    /// Names it in [`crate::InputReply::Choice`], such as `allow-once`.
    pub id: String,
    /// Its button's text.
    pub label: String,
    /// How it reads.
    pub kind: OptionKind,
}

impl InputOption {
    fn of(choice: &InputChoice) -> Self {
        Self {
            id: choice.id().to_owned(),
            label: choice.label().to_owned(),
            kind: match choice.kind() {
                ChoiceKind::Accept => OptionKind::Accept,
                ChoiceKind::Reject => OptionKind::Reject,
                ChoiceKind::Other => OptionKind::Other,
            },
        }
    }
}

/// How an answer reads, so the app can style it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum OptionKind {
    /// Lets the turn go on once; the default.
    Accept,
    /// Turns the request down.
    Reject,
    /// Any other answer.
    Other,
}

/// One question of an [`InputForm::Questions`].
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct QuestionPrompt {
    /// Names it in [`crate::InputReply::Questions`].
    pub id: String,
    /// What it asks.
    pub prompt: String,
    /// A short label for it.
    pub header: Option<String>,
    /// More about it.
    pub help: Option<String>,
    /// The answers it offers.
    pub choices: Vec<QuestionOption>,
    /// Whether an answer may pick several choices.
    pub multiple: bool,
    /// Whether an answer may give the user's own text.
    pub takes_text: bool,
    /// Whether the answer must answer it.
    pub required: bool,
    /// The values of the choices the agent suggests.
    pub suggested: Vec<String>,
}

impl QuestionPrompt {
    fn of(question: &rho_ui_core::Question) -> Self {
        Self {
            id: question.id.clone(),
            prompt: question.prompt.clone(),
            header: question.header.clone(),
            help: question.help.clone(),
            choices: question
                .choices
                .iter()
                .map(|choice| QuestionOption {
                    value: choice.value.clone(),
                    label: choice.label.clone(),
                    description: choice.description.clone(),
                })
                .collect(),
            multiple: question.multiple,
            takes_text: question.takes_text,
            required: question.required,
            suggested: question
                .suggestion
                .as_ref()
                .map(|suggestion| suggestion.choices.clone())
                .unwrap_or_default(),
        }
    }
}

/// One choice a [`QuestionPrompt`] offers.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct QuestionOption {
    /// What an answer sends when it picks this choice.
    pub value: String,
    /// What the user reads.
    pub label: String,
    /// More about it.
    pub description: Option<String>,
}

/// A session's whole transcript, as an attach leaves it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Transcript {
    /// Its entries, in order: an index here is an index in
    /// [`crate::ClientEvent::EntryChanged`].
    pub entries: Vec<TranscriptEntry>,
    /// What it waits on a person for, oldest first.
    pub inputs: Vec<InputPrompt>,
    /// Its turn's state.
    pub state: TurnState,
}
