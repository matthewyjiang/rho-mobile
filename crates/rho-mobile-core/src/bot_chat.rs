//! A bot's session as a chat: what the person and people on Discord wrote,
//! and a box for each message the bot sent. What it did for that stays out
//! while details are hidden, as rho-ui's default bot chat hides them. How a
//! turn ended that sent nothing always shows.

use std::collections::HashSet;

use rho_ui_core::{CutShort, Entry, Row, Session, Timeline, ToolStatus};

use crate::{
    handoff::ModelNames,
    image,
    timeline::{
        index, BotChat, BotChatActivity, BotChatRow, BotReaction, DiscordChatLine, TimelineRow,
    },
};

/// How many of the messages a turn read show before the rest open.
const SHOWN: usize = 4;

/// How much of a reaction the bubble shows.
const REACTION: usize = 12;

/// Where the bot speaks.
#[derive(Clone, Copy)]
pub(crate) enum Seat {
    /// To its person alone.
    Private,
    /// In a Discord channel.
    Channel,
}

/// Whether older history is still unloaded.
#[derive(Clone, Copy)]
pub(crate) enum History {
    /// The loaded window starts at the beginning.
    Complete,
    /// Older entries are still to load.
    Older,
}

/// Whether a post on its way is being written.
#[derive(Clone, Copy)]
pub(crate) enum Writing {
    No,
    Yes,
}

/// Whether this update is the attach replay or a live change.
#[derive(Clone, Copy)]
pub(crate) enum Update {
    Replay,
    Live,
}

/// What a chat projection reads.
pub(crate) struct View<'a> {
    pub timeline: &'a Timeline,
    pub entries: &'a [Entry],
    pub base: usize,
    pub names: &'a ModelNames,
    pub seat: Seat,
    pub history: History,
    pub arrived: &'a HashSet<String>,
}

/// The chat of `session`, whose rows `view` holds.
pub(crate) fn chat(view: &View<'_>, session: &Session, writing: Writing) -> BotChat {
    BotChat {
        rows: rows(view),
        activity: activity(session, writing),
    }
}

fn activity(session: &Session, writing: Writing) -> Option<BotChatActivity> {
    match session.state() {
        rho_ui_core::RunState::Running => Some(match writing {
            Writing::Yes => BotChatActivity::Typing,
            Writing::No => BotChatActivity::Working,
        }),
        rho_ui_core::RunState::Idle
        | rho_ui_core::RunState::NeedsAction
        | rho_ui_core::RunState::Cancelled
        | rho_ui_core::RunState::Failed(_)
        | rho_ui_core::RunState::Unauthenticated(_)
        | rho_ui_core::RunState::NotRestored(_) => None,
    }
}

fn rows(view: &View<'_>) -> Vec<BotChatRow> {
    let source = view.timeline.rows();
    let mut rows = Vec::new();
    for (at, row) in source.iter().enumerate() {
        match row {
            Row::Message(ix) => {
                if let Some(chat) = message(*ix, at, source, view) {
                    rows.push(chat);
                }
            }
            Row::Work(run) => {
                for ix in run.clone() {
                    if let Some(post) = sent_post(ix, view) {
                        rows.push(post);
                    }
                }
            }
        }
        if let Some(ending) = ending_after(at, view) {
            rows.push(ending);
        }
    }
    rows
}

fn message(ix: usize, at: usize, source: &[Row], view: &View<'_>) -> Option<BotChatRow> {
    let entries = view.entries;
    let entry = entries.get(ix)?;
    let id = index(view.base + ix);
    match entry {
        Entry::User(message) if message.asked().is_some() => {
            let asked = message.asked()?;
            let reaction = reaction_to(ix, view.timeline, entries);
            Some(BotChatRow::Discord {
                entry: id,
                messages: asked
                    .messages
                    .iter()
                    .map(|message| DiscordChatLine {
                        name: message.name.clone(),
                        text: message.text.clone(),
                        bot: message.bot,
                        avatar_url: message.avatar_url.clone(),
                        member_avatar_url: message.member_avatar_url.clone(),
                    })
                    .collect(),
                folded: index(asked.messages.len().saturating_sub(SHOWN)),
                older_left_out: asked.older_left_out,
                approval: asked
                    .approved
                    .then(|| format!("Asked for by {} on Discord, approved by you", asked.name)),
                reaction,
            })
        }
        Entry::User(message) if message.origin().is_none() => Some(BotChatRow::Person {
            entry: id,
            text: message.text().to_owned(),
            images: image::attached(view.base + ix, message),
            reaction: reaction_to(ix, view.timeline, entries),
        }),
        Entry::Agent(message) if unsent(ix, at, view) => Some(BotChatRow::Unsent {
            entry: id,
            text: message.text().to_owned(),
        }),
        Entry::Surface(_) => Some(BotChatRow::Detail {
            row: TimelineRow::of(&source[at], &source[..at], entries, view.base, view.names),
        }),
        Entry::Notice(notice) if notice.ends_bot_approval() => Some(BotChatRow::Detail {
            row: TimelineRow::of(&source[at], &source[..at], entries, view.base, view.names),
        }),
        // A post is a row of its own: rho-ui-core leaves it out of the work.
        Entry::Tool(_) => sent_post(ix, view),
        Entry::User(_)
        | Entry::Agent(_)
        | Entry::Notice(_)
        | Entry::Compaction(_)
        | Entry::Handoff(_)
        | Entry::Child(_)
        | Entry::Wake(_)
        | Entry::Thought(_) => None,
    }
}

fn sent_post(ix: usize, view: &View<'_>) -> Option<BotChatRow> {
    let Entry::Tool(tool) = view.entries.get(ix)? else {
        return None;
    };
    let post = tool.post()?;
    if tool.status() != ToolStatus::Done {
        return None;
    }
    Some(BotChatRow::Post {
        entry: index(view.base + ix),
        text: post.text.clone(),
        mentions: post
            .mentions
            .iter()
            .map(|name| format!("@{name}"))
            .collect::<Vec<_>>()
            .join(" "),
        arrived: view.arrived.contains(tool.id()),
    })
}

fn unsent(ix: usize, at: usize, view: &View<'_>) -> bool {
    let Some(turn) = view.timeline.turn_of(at) else {
        return false;
    };
    matches!(
        ending(turn, view),
        Some(Ending::Silent(Some(written))) if written == ix
    )
}

fn ending_after(at: usize, view: &View<'_>) -> Option<BotChatRow> {
    let timeline = view.timeline;
    let turn = timeline.turn_of(at)?;
    let joined = timeline.joined(turn, view.entries);
    if joined.end != turn + 1 || timeline.turn_rows(turn).end != at + 1 {
        return None;
    }
    let (text, failed) = match ending(turn, view)? {
        Ending::Silent(Some(ix)) if timeline.entries_of(turn..turn + 1).contains(&ix) => {
            return None;
        }
        Ending::Silent(_) => ("Ended without an answer.".to_owned(), false),
        Ending::Cut(CutShort::Failed { reason }) => {
            let text = reason
                .as_deref()
                .map(str::trim)
                .filter(|why| !why.is_empty())
                .map_or_else(
                    || "Couldn't answer.".to_owned(),
                    |why| format!("Couldn't answer. {}", in_short(why)),
                );
            (text, true)
        }
        Ending::Cut(cut) => (cut_words(cut), false),
    };
    let entry = timeline
        .rows()
        .get(at)
        .map_or(0, |row| index(view.base + row_start(row)));
    Some(BotChatRow::Ending {
        entry,
        text,
        failed,
    })
}

enum Ending<'a> {
    Cut(&'a CutShort),
    Silent(Option<usize>),
}

fn ending<'a>(turn: usize, view: &View<'a>) -> Option<Ending<'a>> {
    let timeline = view.timeline;
    let entries = view.entries;
    let private = matches!(view.seat, Seat::Private);
    let joined = timeline.joined(turn, entries);
    let last = joined.end.checked_sub(1)?;
    if let Some(cut) = timeline.cut_short(last, entries) {
        return Some(Ending::Cut(cut));
    }
    let whole = joined.start > 0 || matches!(view.history, History::Complete);
    if !whole || !timeline.is_answered(last, entries) {
        return None;
    }
    let mut ran = timeline.entries_of(joined);
    let said = entries.get(ran.clone())?;
    let shown = |entry: &Entry| private && matches!(entry, Entry::Surface(_));
    if said
        .iter()
        .any(|entry| sent(entry) || reaction(entry).is_some() || shown(entry))
    {
        return None;
    }
    let wrote = |ix: &usize| matches!(entries.get(*ix), Some(Entry::Agent(message)) if !message.text().trim().is_empty());
    Some(Ending::Silent(ran.rfind(wrote).filter(|_| private)))
}

fn reaction_to(ix: usize, timeline: &Timeline, entries: &[Entry]) -> Option<BotReaction> {
    if !matches!(entries.get(ix), Some(Entry::User(_))) {
        return None;
    }
    let turn = timeline.turn_of(timeline.row_of(ix)?)?;
    let joined = timeline.joined(turn, entries);
    if joined.start != turn {
        return None;
    }
    let emoji = entries
        .get(timeline.entries_of(joined))?
        .iter()
        .find_map(reaction)?;
    Some(BotReaction {
        shown: emoji.chars().take(REACTION).collect(),
        label: format!("Reacted with {emoji}"),
    })
}

fn sent(entry: &Entry) -> bool {
    matches!(entry, Entry::Tool(tool) if tool.status() == ToolStatus::Done && tool.post().is_some())
}

fn reaction(entry: &Entry) -> Option<&str> {
    match entry {
        Entry::Tool(tool) => tool.reaction(),
        _ => None,
    }
}

fn row_start(row: &Row) -> usize {
    match row {
        Row::Message(ix) => *ix,
        Row::Work(run) => run.start,
    }
}

fn cut_words(cut: &CutShort) -> String {
    match cut {
        CutShort::Stopped => "Stopped".to_owned(),
        CutShort::Refused => "Stopped: content filter".to_owned(),
        CutShort::TokenLimit => "Stopped: token limit".to_owned(),
        CutShort::StepLimit => "Stopped: step limit".to_owned(),
        CutShort::TimedOut => "Stopped: time limit".to_owned(),
        CutShort::Failed { .. } => "Failed".to_owned(),
    }
}

/// The first line of `reason`, without a JSON body a provider answered with.
fn in_short(reason: &str) -> &str {
    let line = reason.lines().next().unwrap_or(reason).trim();
    let cut = line.char_indices().find_map(|(at, _)| {
        let rest = line[at..].strip_prefix('[').unwrap_or(&line[at..]);
        let key = rest.trim_start().strip_prefix('{')?.trim_start();
        (key.starts_with('"') || (key.is_empty() && (at == 0 || line[..at].ends_with(": "))))
            .then_some(at)
    });
    cut.map_or(line, |at| line[..at].trim_end_matches([' ', ':', '(']))
}

/// Posts still on their way, and whether each is typing.
pub(crate) fn note_posts(
    sending: &mut std::collections::HashMap<String, bool>,
    arrived: &mut HashSet<String>,
    known: &mut HashSet<String>,
    entries: &[Entry],
    update: Update,
) {
    let live = matches!(update, Update::Live);
    let mut seen = HashSet::new();
    for entry in entries {
        let Entry::Tool(tool) = entry else { continue };
        if tool.post().is_none() {
            continue;
        }
        match tool.status() {
            ToolStatus::Pending => {
                sending.insert(tool.id().to_owned(), true);
                seen.insert(tool.id().to_owned());
            }
            ToolStatus::Running => {
                sending.entry(tool.id().to_owned()).or_insert(false);
                seen.insert(tool.id().to_owned());
            }
            ToolStatus::Done | ToolStatus::Failed | ToolStatus::Cancelled => {
                let was = sending.remove(tool.id()).is_some();
                let fresh = known.insert(tool.id().to_owned());
                if live && (was || fresh) && tool.status() == ToolStatus::Done {
                    arrived.insert(tool.id().to_owned());
                }
            }
        }
    }
    sending.retain(|id, _| seen.contains(id));
}

/// Whether a post still on its way is being written.
pub(crate) fn typing(sending: &std::collections::HashMap<String, bool>, entries: &[Entry]) -> bool {
    !sending.is_empty()
        && entries.iter().any(
            |entry| matches!(entry, Entry::Tool(tool) if sending.get(tool.id()) == Some(&true)),
        )
}
