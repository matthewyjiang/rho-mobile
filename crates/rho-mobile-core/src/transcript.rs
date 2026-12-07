//! What the client keeps of each session it follows to show it: the
//! rho-ui-core [`Timeline`] over its entries, and the [`TurnClock`] that
//! times the turns the app watches, whose times the device keeps
//! ([`TurnTimes`]). It makes the records `timeline.rs` defines: the whole
//! [`SessionTimeline`] after an attach, then a [`TimelineChange`] for the
//! rows and turns that changed.

use std::{
    sync::Arc,
    time::{Duration, Instant, SystemTime},
};

use rho_ui_core::{
    Continuity, Delay, Entry, Row, RunState, Session, Timed, Timeline, TurnChange, TurnClock,
    TurnInstant, TurnState as Busy,
};

use crate::{
    snapshot::InputPrompt,
    timeline::{
        index, span, RunningTurn, SessionTimeline, TimelineChange, TimelineRow, Turn, TurnDelay,
        TurnState,
    },
    turn_times::TurnTimes,
};

/// A followed session's timeline and turn clock. Both follow the
/// session's entries only once an attach's replay caught up
/// ([`Self::sync`]), as rho-ui's desktop builds a saved session's rows only
/// once its replay is all there.
#[derive(Debug)]
pub(crate) struct Transcript {
    timeline: Timeline,
    clock: TurnClock,
    times: Arc<TurnTimes>,
    /// The first entry changed in place since [`Self::sync`] last ran.
    touched: Option<usize>,
    /// The entries the rows were built from, while the daemon replays the
    /// session over them ([`Continuity::Replaced`]), as rho-ui's desktop
    /// keeps them: the session's own were cut back for the replay.
    shown: Option<Vec<Entry>>,
    /// When the running turn began, and when a retry it waits for goes,
    /// on the wall clock too.
    since: Option<Stamp>,
    until: Option<Stamp>,
}

/// A moment, by its [`Instant`], and its wall-clock time, read once, as
/// the moment is new, so the turn's state reads the same at each event.
// rho-ui-core: `TurnInstant` keeps the running turn's wall-clock start but
// doesn't expose it, and a retry's `until` is an `Instant`: asked for
// `TurnInstant::wall` and a `TurnInstant` until, which would leave no
// `Stamp` here.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Stamp {
    at: Instant,
    wall: SystemTime,
}

impl Stamp {
    /// The moment `at`, keeping `was` if it is the same one; `wall` reads
    /// its wall-clock time.
    fn of(
        was: Option<Self>,
        at: Option<Instant>,
        wall: impl FnOnce(Instant) -> Option<SystemTime>,
    ) -> Option<Self> {
        let at = at?;
        if let Some(was) = was.filter(|was| was.at == at) {
            return Some(was);
        }
        Some(Self {
            at,
            wall: wall(at).unwrap_or_else(SystemTime::now),
        })
    }

    /// The running turn's start, `since`.
    fn since(was: Option<Self>, since: Option<TurnInstant>) -> Option<Self> {
        Self::of(was, since.map(TurnInstant::monotonic), |_| {
            SystemTime::now().checked_sub(since?.elapsed())
        })
    }

    /// The moment a retry goes, `until`, ahead or not.
    fn until(was: Option<Self>, until: Option<Instant>) -> Option<Self> {
        Self::of(was, until, |at| {
            let (now, wall) = (Instant::now(), SystemTime::now());
            match at.checked_duration_since(now) {
                Some(ahead) => wall.checked_add(ahead),
                None => wall.checked_sub(now.duration_since(at)),
            }
        })
    }
}

/// What [`Transcript::sync`] changed: the rows from `rows`, and the turns
/// from `turns`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Changed {
    rows: usize,
    turns: usize,
}

impl Transcript {
    /// Nothing shown yet, keeping turn times in `times`.
    pub(crate) fn new(times: Arc<TurnTimes>) -> Self {
        Self {
            timeline: Timeline::default(),
            clock: TurnClock::default(),
            times,
            touched: None,
            shown: None,
            since: None,
            until: None,
        }
    }

    /// Entry `index` was added or changed.
    pub(crate) fn touch(&mut self, index: usize) {
        self.touched = Some(self.touched.map_or(index, |touched| touched.min(index)));
    }

    /// The session was attached at `now`, with a turn under way for
    /// `elapsed`, if one was: it is the newest, once the replay caught up.
    /// The attach says anew whether a turn runs, and since when, so one
    /// that ran before goes untimed. The rows stand on the entries they
    /// were built from until the replay caught up.
    pub(crate) fn attached(
        &mut self,
        elapsed: Option<Duration>,
        now: TurnInstant,
        continuity: Continuity,
    ) {
        self.clock.forget();
        self.clock.attached(elapsed, now);
        // An attach again before the replay caught up leaves the rows on
        // the entries they were built from.
        if let (Continuity::Replaced { shown, .. }, None) = (continuity, &self.shown) {
            self.shown = Some(shown);
        }
    }

    /// Brings the rows and turns up to date with `session`, caught up, at
    /// `now`, and times the turns that ended. Returns what changed, if
    /// anything did.
    pub(crate) fn sync(&mut self, session: &mut Session, now: TurnInstant) -> Option<Changed> {
        let rows = self.place_rows(session);
        let turns = self.time_turns(session, now);
        self.stamp(session);
        if rows.is_none() && turns.is_none() {
            return None;
        }
        let rows = rows.map_or(self.timeline.rows().len(), |row| {
            row.min(self.timeline.rows().len())
        });
        // The turn holding the row before the first that changed ends at
        // the end of the rows, and its working may grow.
        let holding = rows
            .checked_sub(1)
            .and_then(|row| self.timeline.turn_of(row))
            .unwrap_or(0);
        Some(Changed {
            rows,
            turns: turns
                .map_or(holding, |turn| turn.min(holding))
                .min(self.timeline.turns().len()),
        })
    }

    /// Places the entries `session` added, changed or removed in rows.
    /// Returns the first row that changed, if any did.
    fn place_rows(&mut self, session: &mut Session) -> Option<usize> {
        let removed = session.take_removed();
        // After a replay over the entries shown, only those that differ
        // from what they replaced are new, so the turns before keep their
        // times, a wake's among them.
        let from = match self.shown.take() {
            Some(shown) => Some(session.keep_arrivals(&shown)),
            None => removed,
        };
        let removed = from.map(|from| {
            let left = self.timeline.truncate(from);
            self.clock.truncate(self.timeline.turns().len());
            // The last row left may be a work row that lost steps.
            left.saturating_sub(1)
        });
        let before = self.timeline.rows().len();
        let synced = self.timeline.sync(session.entries());
        let touched = self
            .touched
            .take()
            .and_then(|entry| self.timeline.row_of(entry));
        let added = (synced.added > 0).then_some(before);
        [removed, added, synced.grew, touched]
            .into_iter()
            .flatten()
            .min()
    }

    /// Reads the wall-clock times [`Self::state`] gives, of the running
    /// turn's start and of when a retry goes, as each is first seen.
    fn stamp(&mut self, session: &Session) {
        self.since = Stamp::since(self.since, self.clock.running_since());
        let until = match session.delay() {
            Some(Delay::Retrying { until, .. }) => until,
            _ => None,
        };
        self.until = Stamp::until(self.until, until);
    }

    /// Times the turns that began and ended, from `session`'s state at
    /// `now`, as rho-ui's desktop does (its `transcript.rs` and
    /// `session_view.rs`), and keeps their times. Returns the first turn
    /// whose time changed, if any did.
    // rho-ui-core: this glue between `Timeline` and `TurnClock` (saved
    // times by prompt, and a split at each steer or wake) repeats rho-ui's
    // desktop: asked to move to rho-ui-core as one timer both apps use.
    fn time_turns(&mut self, session: &Session, now: TurnInstant) -> Option<usize> {
        let entries = session.entries();
        let mut timed = Vec::new();
        let known = self.clock.turns();
        let count = self.timeline.turns().len();
        let saved: Vec<Option<Duration>> = (known..count)
            .map(|turn| prompt_id(&self.timeline, turn, entries).and_then(|id| self.times.get(id)))
            .collect();
        self.clock.extend(saved);
        // The daemon's replay can't tell a steer from a prompt, so each
        // opens a turn of its own, as a wake does: the turn it joined ends.
        for turn in known..count {
            let opener = opener(&self.timeline, turn, entries);
            let steer = matches!(opener, Some(Entry::User(prompt)) if prompt.is_steer());
            if steer || matches!(opener, Some(Entry::Wake(_))) {
                timed.extend(self.clock.split(turn, now));
            }
        }
        let busy = if session.state().is_busy() {
            Busy::Running
        } else {
            Busy::Idle
        };
        if let Some(TurnChange::Ended(ended)) = self.clock.caught_up(busy, now) {
            timed.extend(ended);
        }
        timed
            .into_iter()
            .map(|Timed { turn, took }| {
                if let Some(id) = prompt_id(&self.timeline, turn, entries) {
                    self.times.record(id, took);
                }
                turn
            })
            .min()
    }

    /// The whole timeline, with `inputs` and `state`.
    pub(crate) fn whole(
        &self,
        session: &Session,
        inputs: Vec<InputPrompt>,
        state: TurnState,
    ) -> SessionTimeline {
        let TimelineChange { rows, turns, .. } =
            self.change(session, Changed { rows: 0, turns: 0 });
        SessionTimeline {
            rows,
            turns,
            inputs,
            state,
        }
    }

    /// The rows and turns `changed` names, as records.
    pub(crate) fn change(&self, session: &Session, changed: Changed) -> TimelineChange {
        let entries = self.shown.as_deref().unwrap_or(session.entries());
        let rows = self.timeline.rows().get(changed.rows..).unwrap_or_default();
        let turns = changed.turns..self.timeline.turns().len();
        TimelineChange {
            rows_from: index(changed.rows),
            rows: rows
                .iter()
                .map(|row| TimelineRow::of(row, entries))
                .collect(),
            turns_from: index(changed.turns),
            turns: turns.map(|turn| self.turn(turn, entries)).collect(),
        }
    }

    /// Where `session`'s turn stands, with the turn that runs, as
    /// [`Self::sync`] last timed it. A busy session's turn is timed once
    /// synced; before, as while an attach replays, it reads as idle.
    pub(crate) fn state(&self, session: &Session) -> TurnState {
        let running = self.since.map(|since| RunningTurn {
            index: self
                .clock
                .running_turn()
                .filter(|&turn| turn < self.timeline.turns().len())
                .map(index),
            since: since.wall,
            delay: session.delay().map(|delay| match delay {
                Delay::Queued => TurnDelay::Queued,
                Delay::Compacting => TurnDelay::Compacting,
                Delay::Retrying { reason, .. } => TurnDelay::Retrying {
                    reason,
                    until: self.until.map(|until| until.wall),
                },
            }),
        });
        match (session.state(), running) {
            (RunState::Running, Some(turn)) => TurnState::Running { turn },
            (RunState::NeedsAction, Some(turn)) => TurnState::NeedsYou { turn },
            (RunState::Idle | RunState::Running | RunState::NeedsAction, _) => TurnState::Idle,
            (RunState::Cancelled, _) => TurnState::Cancelled,
            (RunState::Failed(message), _) => TurnState::Failed {
                message: message.clone(),
            },
            (RunState::NotRestored(message), _) => TurnState::NotRestored {
                message: message.clone(),
            },
        }
    }

    fn turn(&self, turn: usize, entries: &[Entry]) -> Turn {
        let working = self.timeline.working(turn);
        Turn {
            rows: span(self.timeline.turn_rows(turn)),
            pinned: working
                .clone()
                .into_iter()
                .flatten()
                .filter(|&row| !self.timeline.folds_in_working(turn, row, entries))
                .map(index)
                .collect(),
            working: working.map(span),
            took: self.clock.took(turn),
        }
    }
}

/// The entry that opens `turn`: its prompt, steer, or wake.
// rho-ui-core: `Timeline::opener(turn, entries)`, which rho-ui's desktop
// repeats too.
fn opener<'a>(timeline: &Timeline, turn: usize, entries: &'a [Entry]) -> Option<&'a Entry> {
    let row = *timeline.turns().get(turn)?;
    let Row::Message(entry) = timeline.rows().get(row)? else {
        return None;
    };
    entries.get(*entry)
}

/// The message ID of `turn`'s prompt or steer, which keys its time; none
/// for a turn the daemon began itself.
fn prompt_id<'a>(timeline: &Timeline, turn: usize, entries: &'a [Entry]) -> Option<&'a str> {
    match opener(timeline, turn, entries)? {
        Entry::User(prompt) => Some(prompt.id()),
        _ => None,
    }
}
