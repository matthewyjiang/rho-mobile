//! The session list as the app takes it: records of rho-ui-core's
//! [`SessionList`] laid out in sections ([`SessionListing`]), and the
//! conversion that lays it out.

use std::collections::HashMap;

use rho_ui_core::{
    session_list::{
        shelf::{self, Shelf},
        AskLine, Family, Fold, Item, LeadsLine, Named, Origin, Phase, PrState, Progress, Rollup,
        Row, SessionList, Status, Stream, StreamKind, SHELF_PAGE,
    },
    Kind, RunEnd, SessionKey, SessionPullRequests,
};

use super::moves::{self, SessionMove};

/// The session list as the app draws it: its sections, in order, and the
/// sessions their lines point at.
#[derive(Clone, Debug, Default, PartialEq, Eq, uniffi::Record)]
pub struct SessionListing {
    /// What the list shows, top to bottom, as rho-ui's sidebar lays it
    /// out: the leads' cards, the active sessions, then each shelf.
    pub sections: Vec<ListSection>,
    /// Every listed session, whatever the search, the filter and the folds
    /// show, but the subagents the list hides: [`ListItem`]s point into
    /// it.
    pub rows: Vec<ListRow>,
}

/// One part of the list: a lead's card, under the leads' header if it is
/// the first; the active sessions, under theirs when leads come before
/// them; or a shelf.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ListSection {
    /// Which part, the same from one listing to the next: `leads` for the
    /// first card, `lead-<machine>/<session>` for each other, `sessions`
    /// for the active sessions with or without their header,
    /// `shelf-snoozed`, `shelf-settled`.
    pub id: String,
    /// What heads it, if anything.
    pub header: Option<SectionHeader>,
    /// What it shows, in order.
    pub lines: Vec<ListLine>,
}

/// What heads a section.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SectionHeader {
    /// The header over the active leads, which come first; it folds their
    /// cards.
    Leads {
        /// The leads the search and the filter show.
        count: u32,
        /// Those whose family waits for the person.
        waiting: u32,
        /// The others whose own turn ended since a person last saw it.
        done: u32,
        /// Whether their cards show.
        fold: ListFold,
        /// What a tap on it toggles.
        toggle: ListToggle,
    },
    /// The header over the active sessions that follow the leads.
    Sessions,
    /// A shelf's header: it opens and folds the shelf.
    Shelf {
        /// Which.
        shelf: Shelf,
        /// What it says, as rho-ui-core's `Shelf::label` words it.
        label: String,
        /// The families on it the search and the filter show.
        count: u32,
        /// Whether it shows its sessions.
        fold: ListFold,
        /// What a tap on it toggles.
        toggle: ListToggle,
    },
}

/// One line of a section, under an ID that stays as the list changes.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ListLine {
    /// Unique in the listing: what it is, and the session it is of.
    pub id: String,
    /// What it shows.
    pub item: ListItem,
}

/// One session in the list.
#[expect(
    clippy::struct_excessive_bools,
    reason = "the row is a UniFFI view model; pinned, away, heard-only and finished are independent row states"
)]
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ListRow {
    /// The machine it runs on, as the app named it in
    /// [`crate::Machine::id`].
    pub machine: String,
    /// The session's ID on that machine's daemon.
    pub id: String,
    /// rho's title for it, or until it has one, "Untitled".
    pub title: String,
    /// The title as a child's line and a workstream show it, without the
    /// Markdown a first prompt may open with.
    pub plain_title: String,
    /// The projects it works in, by folder name: its own folder, or a
    /// lead's projects; none for a lead given none.
    pub projects: Vec<String>,
    /// [`Self::projects`] in words, as rho-ui's sidebar names them: one
    /// alone, two as `rho-ui + rho`, more as `rho-ui + 2 more`; empty with
    /// none.
    pub project_names: String,
    /// What it is doing, as its row says it at its right; `None` when the
    /// row says only its age.
    pub status: Option<Mark>,
    /// The person pinned it: it stays on top of the active list.
    pub pinned: bool,
    /// When a snoozed session wakes, or woke, in Unix seconds.
    pub wakes: Option<i64>,
    /// Under a session that started it, it is settled or snoozed apart
    /// from that one's family: its line is muted.
    pub away: bool,
    /// Only a machine rho doesn't reach lists it, through one it does:
    /// its row shows what was last heard, but opens nothing.
    pub heard_only: bool,
    /// rho or the person marked it Done, and nothing ran since: as a
    /// workstream, its line is muted.
    pub finished: bool,
    /// When it last changed, in Unix seconds.
    pub updated: i64,
    /// The moves its row offers, as rho-ui's sidebar offers them: a pin or
    /// an unpin, the snoozes, then Settle or Restore. No snooze, Settle or
    /// Restore while it, or its family, is busy or pinned, and nothing for
    /// one its daemon saved nothing of.
    pub moves: Vec<SessionMove>,
    /// What the machine that started it last heard of it, when a session
    /// or an outside agent of another machine started it: rho-ui's sidebar
    /// tags such a row with the machine it runs on, "on mac", by the app's
    /// name for [`Self::machine`], else this one's, and says when the two
    /// machines were unlinked; a [`ListItem::Held`] session says it on its
    /// second line.
    pub heard: Option<Heard>,
    /// Where it came from, when a linked machine started it for an outside
    /// agent there, such as an MCP client: rho-ui's sidebar tags such a
    /// row "from node0 · grok" on a [`ListItem::Session`] line alone, as
    /// it draws it only on an active session folded under nothing: not
    /// under a holder, whose line says it. Its session's header says it
    /// either way.
    pub origin: Option<SessionOrigin>,
}

/// What the machine whose session or outside agent started a session on
/// another machine last heard of it: rho-ui-core's `session_list::Heard`,
/// whose `only` is [`ListRow::heard_only`].
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Heard {
    /// What the starting machine calls the session's machine.
    pub machine: String,
    /// Since when, in Unix seconds, the starting machine hears no more of
    /// it, as the two machines were unlinked; `None` while they are linked.
    pub detached_since: Option<i64>,
}

/// Where a session a linked machine started for an outside agent there
/// came from: rho-ui-core's `session_list::Origin`.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SessionOrigin {
    /// The machine that started it, as the app names it
    /// ([`crate::Machine::id`]); for one the app reaches only through a
    /// link, an id that names none of the app's machines.
    pub machine: String,
    /// The name that machine's daemon gave itself as the app connected to
    /// it; `None` for one the app hasn't reached.
    pub name: Option<String>,
    /// The name of the MCP server token the agent called with, if that
    /// machine named it: a label, never a credential.
    pub via: Option<String>,
}

impl SessionOrigin {
    fn of(origin: Origin) -> Self {
        let Origin {
            machine, name, via, ..
        } = origin;
        Self {
            machine: machine.as_str().to_owned(),
            name: name.as_deref().map(str::to_owned),
            via: via.as_deref().map(str::to_owned),
        }
    }
}

/// What a row or a workstream says it is doing: a kind for its icon and
/// color, and the desktop's word for it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Mark {
    /// Which, for its icon and color.
    pub kind: MarkKind,
    /// How far a workstream got, before `word` as rho-ui's rollup line
    /// shows it: "2 of 4 merged", "#320"; `None` for a session's own
    /// status, and for a workstream whose pull requests weren't read yet.
    pub progress: Option<String>,
    /// As rho-ui says it: "Needs you", "Queued · 2 ahead", "Failed".
    pub word: String,
}

/// What a [`Mark`] says, as rho-ui draws it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum MarkKind {
    /// It, or a session under it, waits for the person.
    NeedsYou,
    /// Its runtime couldn't restore the conversation.
    CantRestore,
    /// A turn runs.
    Working,
    /// It asks the session that started it.
    Asking,
    /// No turn runs, but background work it waits on does.
    Waiting,
    /// It waits for a slot in a concurrency budget.
    Queued,
    /// Its agent watches a pull request.
    Watching,
    /// Its turn ended since a person last saw it; or a workstream rho or
    /// the person marked Done.
    Done,
    /// A subagent's run finished by itself.
    Finished,
    /// A subagent's run failed.
    Failed,
    /// Someone stopped a subagent's run.
    Stopped,
    /// A worker's pull request merged.
    Merged,
    /// An open pull request's checks fail.
    CiFailing,
    /// An open pull request's checks run.
    CiRunning,
    /// Open pull requests' checks pass.
    CiPassed,
    /// A worker's pull request is a draft.
    Draft,
    /// A worker's pull request closed unmerged.
    Closed,
    /// A pull request is open, with no checks to say.
    Open,
    /// Nothing runs, and nothing else says anything.
    Idle,
}

/// Whether a fold, a shelf or the leads show what they hold.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ListFold {
    /// The person opened it.
    Open,
    /// Folded: a tap opens it.
    Closed,
    /// Held open by the search or the filter: a tap can't close it.
    Held,
}

/// What a line shows, as rho-ui's sidebar has it (rho-ui-core's
/// `session_list::Item`). `row`, `lead` and `starter` index
/// [`SessionListing::rows`].
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ListItem {
    /// An active lead's own row, atop its card.
    Lead {
        /// The lead.
        row: u32,
    },
    /// In a lead's card, a request under it that waits on the person.
    /// Tapping it opens the asking session.
    Ask {
        /// The asking session.
        row: u32,
        /// The request, as the daemon numbered it.
        input: u64,
        /// What it asks, as the agent wrote it.
        question: String,
    },
    /// In a lead's card, a workstream: a session the lead started.
    Stream {
        /// The workstream's session.
        row: u32,
        /// An orchestrator over workers, or a worker on its own.
        kind: StreamKind,
        /// What it comes to, with its workers.
        mark: Mark,
    },
    /// In a lead's card, the line over its finished workstreams, which
    /// follow it as [`ListItem::Stream`]s while it shows them.
    LeadDone {
        /// How many it holds.
        count: u32,
        /// Whether they show.
        fold: ListFold,
        /// What a tap on it toggles.
        toggle: ListToggle,
    },
    /// An active session, drawn in full.
    Session {
        /// The session.
        row: u32,
    },
    /// Under a session that started others, or a holder: what they come
    /// to, and whether they show under it as [`ListItem::Child`] (or
    /// [`ListItem::Held`] under a holder) or [`ListItem::Shelved`].
    Fold {
        /// Every one that shows.
        agents: u32,
        /// Those that wait for the person.
        waiting: u32,
        /// Those that are Done.
        done: u32,
        /// Those that work.
        working: u32,
        /// Whether they show.
        fold: ListFold,
        /// What a tap on it toggles.
        toggle: ListToggle,
    },
    /// A session another started, under its fold, on one line.
    Child {
        /// The session.
        row: u32,
    },
    /// The line over the sessions of an active family settled or snoozed
    /// on their own, which follow it as [`ListItem::Child`] (or
    /// [`ListItem::Held`] under a holder) while open.
    Settled {
        /// How many it holds.
        count: u32,
        /// Whether they show.
        fold: ListFold,
        /// What a tap on it toggles.
        toggle: ListToggle,
    },
    /// The line of an outside agent of a machine's, such as an MCP client
    /// of its `rho mcp serve`, over the sessions it started on linked
    /// machines, as a session is over those it started: rho-ui's "grok via
    /// MCP", with its machine's tag when there is more than one machine.
    /// It is no session, so no row: it opens none and offers no move, and
    /// a tap opens or closes the [`ListItem::Fold`] under it, when there is
    /// one: there is none while all its sessions are settled or snoozed on
    /// their own, under its [`ListItem::Settled`] line.
    Holder {
        /// The name of the MCP server token the agent called with: "grok".
        name: String,
        /// The machine whose agent it is, as the app named it in
        /// [`crate::Machine::id`].
        machine: String,
        /// What a tap on it toggles: the fold under it.
        toggle: ListToggle,
    },
    /// A session under a holder's fold or settled line on the active shelf,
    /// on two lines: a child's, then the machine it runs on
    /// ([`ListRow::machine`], or as the starting machine calls it,
    /// [`ListRow::heard`]). On the other shelves a holder's sessions are
    /// [`ListItem::Shelved`] lines, nested.
    Held {
        /// The session.
        row: u32,
    },
    /// A snoozed or settled session, on one line.
    Shelved {
        /// The session.
        row: u32,
        /// Under its starter's fold, so indented as a child is.
        nested: bool,
    },
    /// Under an open shelf that holds sessions back: shows `count` more.
    More {
        /// How many the next page adds.
        count: u32,
        /// What a tap on it toggles.
        toggle: ListToggle,
    },
}

/// What a tap on the list opens, folds or pages.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ListToggle {
    /// The leads' cards, under their header.
    Leads,
    /// The fold under a session that started others, or under a holder.
    Fold {
        /// The starter's machine.
        machine: String,
        /// The starter, or a holder, as `holder:<name>`.
        session: String,
    },
    /// The settled line of a starter's fold, or a lead's done line.
    Settled {
        /// The starter's machine.
        machine: String,
        /// The starter, the lead, or a holder, as `holder:<name>`.
        session: String,
    },
    /// A shelf, by its header.
    Shelf {
        /// Which.
        shelf: Shelf,
    },
    /// A shelf's next page.
    More {
        /// Which.
        shelf: Shelf,
    },
}

/// rho-ui-core's, which the app sees as it is.
#[uniffi::remote(Enum)]
pub enum Shelf {
    /// The active list, which shows each session in full.
    Active,
    /// Snoozed until a time.
    Snoozed,
    /// Settled, by the person's mark or a long quiet.
    Settled,
}

/// rho-ui-core's, which the app sees as it is.
#[uniffi::remote(Enum)]
pub enum StreamKind {
    /// An orchestrator, which starts a worker per pull request; or any
    /// session the lead started that started others.
    Orchestrator,
    /// A worker the lead started itself, for one pull request.
    Worker,
}

/// `list`'s sections and rows as the app takes them.
pub(super) fn listing<'a>(
    list: &SessionList,
    named: impl Fn(Kind, Option<usize>, &[usize]) -> Named<'a>,
    pull_requests: &HashMap<SessionKey, SessionPullRequests>,
) -> SessionListing {
    let mut index: HashMap<&SessionKey, u32> = HashMap::new();
    let rows = list
        .rows()
        .enumerate()
        .map(|(ix, row)| {
            index.insert(&row.id, count(ix));
            list_row(list, row, &named)
        })
        .collect();
    let at = |ix: usize| {
        let at = index.get(&list.row_at(ix).id).copied();
        debug_assert!(at.is_some(), "the list points at a row it hides");
        at
    };
    SessionListing {
        sections: sections(list, &at, pull_requests),
        rows,
    }
}

/// `list`'s items in sections, by where its headers and cards begin; see
/// [`ListSection`]. The leads' header heads the first card.
fn sections(
    list: &SessionList,
    at: &impl Fn(usize) -> Option<u32>,
    pull_requests: &HashMap<SessionKey, SessionPullRequests>,
) -> Vec<ListSection> {
    fn start(sections: &mut Vec<ListSection>, id: String, header: Option<SectionHeader>) {
        sections.push(ListSection {
            id,
            header,
            lines: Vec::new(),
        });
    }
    let mut sections: Vec<ListSection> = Vec::new();
    // Whether the last section takes the next line: not after a card's end.
    let mut open = false;
    for &item in list.items() {
        let header = match item {
            Item::Leads(line) => Some(("leads".to_owned(), leads_header(line))),
            Item::Sessions => Some(("sessions".to_owned(), SectionHeader::Sessions)),
            Item::Header(shelf) => Some((
                format!("shelf-{}", shelf.label().to_lowercase()),
                SectionHeader::Shelf {
                    shelf,
                    label: shelf.label().to_owned(),
                    count: count(list.count(shelf)),
                    fold: if list.is_open(shelf) {
                        ListFold::Open
                    } else {
                        ListFold::Closed
                    },
                    toggle: ListToggle::Shelf { shelf },
                },
            )),
            _ => None,
        };
        if let Some((id, header)) = header {
            start(&mut sections, id, Some(header));
            open = true;
            continue;
        }
        if item == Item::LeadEnd {
            open = false;
            continue;
        }
        let Some(line) = line(list, item, at, pull_requests) else {
            continue;
        };
        let first_card = |sections: &[ListSection]| {
            sections
                .last()
                .is_some_and(|last| last.id == "leads" && last.lines.is_empty())
        };
        if matches!(item, Item::Lead(_)) {
            if !(open && first_card(&sections)) {
                start(&mut sections, line.id.clone(), None);
            }
        } else if !open {
            start(&mut sections, "sessions".to_owned(), None);
        }
        open = true;
        if let Some(last) = sections.last_mut() {
            last.lines.push(line);
        }
    }
    sections
}

fn leads_header(line: LeadsLine) -> SectionHeader {
    SectionHeader::Leads {
        count: count(line.count),
        waiting: count(line.waiting),
        done: count(line.done),
        fold: list_fold(line.fold),
        toggle: ListToggle::Leads,
    }
}

fn list_fold(fold: Fold) -> ListFold {
    match fold {
        Fold::Open => ListFold::Open,
        Fold::Closed => ListFold::Closed,
        Fold::Showing => ListFold::Held,
    }
}

pub(super) fn list_row<'a>(
    list: &SessionList,
    row: &Row,
    named: &impl Fn(Kind, Option<usize>, &[usize]) -> Named<'a>,
) -> ListRow {
    let mut projects: Vec<String> = Vec::new();
    for (name, _) in named(row.kind, Some(row.workspace), &row.added) {
        // Two checkouts of one project are one project.
        if !projects.iter().any(|known| known == name) {
            projects.push(name.to_owned());
        }
    }
    ListRow {
        machine: row.id.machine.as_str().to_owned(),
        id: row.id.id.as_str().to_owned(),
        title: row.title().to_string(),
        plain_title: row.display_title().to_string(),
        project_names: project_names(&projects),
        projects,
        status: row.status().map(status_mark),
        pinned: row.pinned.is_some(),
        wakes: shelf::wakes(row.mark),
        away: row.away(),
        heard_only: row.only_heard(),
        finished: row.finished(),
        updated: row.updated,
        moves: moves::moves(row),
        heard: row.heard.as_ref().map(|heard| Heard {
            machine: heard.machine.to_string(),
            detached_since: heard.detached_since,
        }),
        origin: list.origin(row).map(SessionOrigin::of),
    }
}

/// A line's item `item`, its rows by `at`, under its ID; `None` for an
/// item that heads or ends a section, and for what the phone never lists:
/// drafts, which it makes none of, and the gap the desktop stretches above
/// the shelves.
fn line(
    list: &SessionList,
    item: Item,
    at: &impl Fn(usize) -> Option<u32>,
    pull_requests: &HashMap<SessionKey, SessionPullRequests>,
) -> Option<ListLine> {
    let key = |ix: usize| line_key(list.row_at(ix));
    let (id, item) = match item {
        Item::Draft(_)
        | Item::Gap
        | Item::Leads(_)
        | Item::Sessions
        | Item::Header(_)
        | Item::LeadEnd => return None,
        Item::Lead(ix) => (format!("lead-{}", key(ix)), ListItem::Lead { row: at(ix)? }),
        Item::Ask(line) => {
            let asked = asked(list, line)?;
            (
                asked.id,
                ListItem::Ask {
                    row: at(line.row)?,
                    input: asked.input,
                    question: asked.question,
                },
            )
        }
        Item::Stream(ix) => {
            let stream = list.stream_at(ix);
            // A workstream's workers show nowhere here, as on the desktop:
            // its orchestrator's and its lead's agents list them
            // (`agents.rs`); the one that asks shows under its Ask.
            (
                stream_id(list, stream),
                ListItem::Stream {
                    row: at(stream.row)?,
                    kind: stream.kind,
                    mark: stream_mark(list, stream, pull_requests),
                },
            )
        }
        Item::LeadDone(line) => (
            format!("done-{}", key(line.lead)),
            ListItem::LeadDone {
                count: count(line.count),
                fold: list_fold(line.fold),
                toggle: settled_toggle(list, line.lead),
            },
        ),
        Item::Session(ix) => (
            format!("session-{}", key(ix)),
            ListItem::Session { row: at(ix)? },
        ),
        Item::Fold(line) => (
            format!("fold-{}", key(line.starter)),
            ListItem::Fold {
                agents: count(line.counts.agents),
                waiting: count(line.counts.waiting),
                done: count(line.counts.done),
                working: count(line.counts.working),
                fold: list_fold(line.fold),
                toggle: fold_toggle(list, line.starter),
            },
        ),
        Item::Child(ix) => (
            format!("child-{}", key(ix)),
            ListItem::Child { row: at(ix)? },
        ),
        Item::Holder(ix) => (
            format!("holder-{}", key(ix)),
            ListItem::Holder {
                // A holder's row is titled with its name.
                name: list.row_at(ix).title().to_string(),
                machine: machine_of(list, ix),
                toggle: fold_toggle(list, ix),
            },
        ),
        Item::Held(ix) => (format!("held-{}", key(ix)), ListItem::Held { row: at(ix)? }),
        Item::Settled(line) => (
            format!("settled-{}", key(line.starter)),
            ListItem::Settled {
                count: count(line.count),
                fold: if line.open {
                    ListFold::Open
                } else {
                    ListFold::Closed
                },
                toggle: settled_toggle(list, line.starter),
            },
        ),
        Item::Shelved(ix) => (
            format!("shelved-{}", key(ix)),
            ListItem::Shelved {
                row: at(ix)?,
                nested: matches!(list.row_at(ix).family, Family::Started { .. }),
            },
        ),
        Item::More(shelf) => (
            format!("more-{}", shelf.label().to_lowercase()),
            ListItem::More {
                count: count(list.held_back(shelf).min(SHELF_PAGE)),
                toggle: ListToggle::More { shelf },
            },
        ),
    };
    Some(ListLine { id, item })
}

/// The toggle of the fold under row `ix`, a session's or a holder's.
fn fold_toggle(list: &SessionList, ix: usize) -> ListToggle {
    ListToggle::Fold {
        machine: machine_of(list, ix),
        session: session_of(list, ix),
    }
}

/// The toggle of the settled line of row `ix`'s fold, or of its card's
/// done line if it is a lead.
fn settled_toggle(list: &SessionList, ix: usize) -> ListToggle {
    ListToggle::Settled {
        machine: machine_of(list, ix),
        session: session_of(list, ix),
    }
}

fn machine_of(list: &SessionList, ix: usize) -> String {
    list.row_at(ix).id.machine.to_string()
}

fn session_of(list: &SessionList, ix: usize) -> String {
    list.row_at(ix).id.id.as_str().to_owned()
}

fn status_mark(status: Status) -> Mark {
    let kind = match status {
        Status::Working(_) => MarkKind::Working,
        Status::NeedsYou(_) => MarkKind::NeedsYou,
        Status::Asking => MarkKind::Asking,
        Status::Background => MarkKind::Waiting,
        Status::Watching => MarkKind::Watching,
        Status::Done => MarkKind::Done,
        Status::CantRestore => MarkKind::CantRestore,
        Status::Queued(_) => MarkKind::Queued,
        Status::Ended(RunEnd::Done) => MarkKind::Finished,
        Status::Ended(RunEnd::Failed) => MarkKind::Failed,
        Status::Ended(RunEnd::Stopped) => MarkKind::Stopped,
    };
    Mark {
        kind,
        progress: None,
        word: status.word().to_string(),
    }
}

/// `row`'s session as a line's ID names it: `<machine>/<session>`.
pub(super) fn line_key(row: &Row) -> String {
    format!("{}/{}", row.id.machine, row.id.id.as_str())
}

/// The request an ask line points at, as its line shows it.
pub(super) struct Asked {
    /// The line's ID: `ask-<machine>/<session>-<input>`.
    pub(super) id: String,
    /// The request, as the daemon numbered it.
    pub(super) input: u64,
    /// What it asks, as the agent wrote it.
    pub(super) question: String,
}

/// The request ask `line` points at; `None` for one its row no longer
/// has.
pub(super) fn asked(list: &SessionList, line: AskLine) -> Option<Asked> {
    let asker = list.row_at(line.row);
    let request = asker.asks.get(line.ask);
    debug_assert!(request.is_some(), "an ask the row has");
    let request = request?;
    let input = request.id().as_u64();
    Some(Asked {
        id: format!("ask-{}-{input}", line_key(asker)),
        input,
        question: request.title().to_owned(),
    })
}

/// Workstream `stream`'s line ID: `stream-<machine>/<session>`.
pub(super) fn stream_id(list: &SessionList, stream: &Stream) -> String {
    format!("stream-{}", line_key(list.row_at(stream.row)))
}

/// What workstream `stream` comes to, with its workers: rho-ui-core's
/// rollup of their states and pull requests, as the desktop's line reads
/// it.
pub(super) fn stream_mark(
    list: &SessionList,
    stream: &Stream,
    pull_requests: &HashMap<SessionKey, SessionPullRequests>,
) -> Mark {
    rollup_mark(list.rollup(stream, |key| pr_state(pull_requests, key)))
}

/// What `rollup` comes to on a row, as rho-ui's line reads it.
pub(super) fn rollup_mark(rollup: Rollup) -> Mark {
    let mut mark = phase_mark(rollup.phase);
    mark.progress = rollup.progress.map(Progress::label);
    mark
}

/// What a rollup reads of session `key`'s pull request in `pull_requests`:
/// its branch's, else the last linked one read, as rho-ui's sidebar marks
/// it.
// rho-ui-core: which pull request marks a session is rho-ui's
// (`pull_requests.rs`, `PullRequests::mark`), restated here.
pub(super) fn pr_state(
    pull_requests: &HashMap<SessionKey, SessionPullRequests>,
    key: &SessionKey,
) -> Option<PrState> {
    let set = pull_requests.get(key)?;
    let pr = set.branch_pull_request().or_else(|| {
        set.linked
            .iter()
            .rev()
            .find_map(|linked| linked.summary.as_ref())
    })?;
    Some(PrState {
        number: pr.id.number,
        state: pr.state,
        checks: pr.rollup,
    })
}

pub(super) fn phase_mark(phase: Phase) -> Mark {
    let kind = match phase {
        Phase::NeedsYou => MarkKind::NeedsYou,
        Phase::CantRestore => MarkKind::CantRestore,
        Phase::Done => MarkKind::Done,
        Phase::Merged => MarkKind::Merged,
        Phase::Working => MarkKind::Working,
        Phase::Asking => MarkKind::Asking,
        Phase::Queued(_) => MarkKind::Queued,
        Phase::CiFailing => MarkKind::CiFailing,
        Phase::CiRunning => MarkKind::CiRunning,
        Phase::CiPassed => MarkKind::CiPassed,
        Phase::Draft => MarkKind::Draft,
        Phase::Closed => MarkKind::Closed,
        Phase::Open => MarkKind::Open,
        Phase::Idle => MarkKind::Idle,
    };
    Mark {
        kind,
        progress: None,
        word: phase.word(),
    }
}

// rho-ui-core: naming a session's projects together is rho-ui's
// (`project_stack::names`), restated here.
/// `projects` in words: one alone, two as `rho-ui + rho`, more as
/// `rho-ui + 2 more`; empty with none.
pub(super) fn project_names(projects: &[String]) -> String {
    match projects {
        [] => String::new(),
        [one] => one.clone(),
        [first, second] => format!("{first} + {second}"),
        [first, rest @ ..] => format!("{first} + {} more", rest.len()),
    }
}

/// A count for the app, which no list comes near overflowing.
pub(super) fn count(n: usize) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}

#[cfg(test)]
mod tests {
    use super::project_names;

    /// A session's projects read as rho-ui's sidebar reads them: two by
    /// name, more counted, rather than a list cut off mid-word.
    #[test]
    fn projects_are_named_as_the_sidebar_names_them() {
        let named = |projects: &[&str]| {
            project_names(&projects.iter().map(|&p| p.to_owned()).collect::<Vec<_>>())
        };
        assert_eq!(named(&[]), "");
        assert_eq!(named(&["rho-ui"]), "rho-ui");
        assert_eq!(named(&["rho", "rho-ui"]), "rho + rho-ui");
        assert_eq!(
            named(&["rho-mobile", "rho-ui", "rho"]),
            "rho-mobile + 2 more"
        );
    }
}
