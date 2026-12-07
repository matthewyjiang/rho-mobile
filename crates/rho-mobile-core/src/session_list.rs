//! The session list: every machine's saved sessions and the jobs under way
//! there, one row each, ranked for the phone.
//!
//! Each connection follows its daemon's jobs ([`follow`]) as rho-ui-core's
//! `JobFeed` asks: refresh, show the rows, then wait for a change or a
//! timer. A read that fails keeps the rows last read, says the list is
//! stale ([`ListState::Stale`]), and is tried again.
//!
//! Interim: rho-ui's desktop ranks its sidebar with a richer, GUI-free
//! model (`rho_ui_core::session_list::SessionList`: shelves, families of
//! started sessions); the Client may expose that rather than [`rank`].

use std::{
    cmp::Reverse,
    collections::{BTreeMap, BTreeSet},
    time::Duration,
};

use rho_ui_core::{Daemon, DaemonError, JobActivity, JobFeed, Jobs, SessionSummary};

use crate::event::ListState;

// rho-ui-core: the job feed's loop and its poll intervals live in rho-ui's
// desktop (`app/jobs.rs`, `JOB_POLL`, `AWAITED_POLL`), so they are
// restated here.

/// How often a daemon that pushes nothing (before rho 3.10) is listed
/// again, and how soon a read that failed is tried again: rho-ui's
/// `JOB_POLL`, whose round trip measured under a millisecond.
const JOB_POLL: Duration = Duration::from_secs(1);

/// How often a daemon that pushes its jobs is asked again for the
/// sessions' background work while one waits on some, whose end no push
/// may announce: rho-ui's `AWAITED_POLL`.
const AWAITED_POLL: Duration = Duration::from_secs(10);

/// One session in the list.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SessionRow {
    /// The machine it runs on, as the app named it in
    /// [`crate::Machine::id`].
    pub machine: String,
    /// The session's ID on that machine's daemon.
    pub id: String,
    /// rho's title for it, or its first prompt, once it has one.
    pub title: Option<String>,
    /// The folder it works in, on its machine.
    pub cwd: String,
    /// What it is doing.
    pub activity: Activity,
    /// When it last changed, in Unix seconds.
    pub updated: i64,
}

/// What a session is doing, as the list ranks it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, uniffi::Enum)]
pub enum Activity {
    /// It waits for a person: an approval or a question.
    NeedsYou,
    /// A turn runs, waits for a slot, or its background work runs.
    Working,
    /// Nothing runs.
    Idle,
}

/// Sorts `rows`: Needs-you first, then working, then the rest, each newest
/// first. Interim; see the module's comment.
pub fn rank(rows: &mut [SessionRow]) {
    rows.sort_by(|a, b| {
        (a.activity, Reverse(a.updated), &a.machine, &a.id).cmp(&(
            b.activity,
            Reverse(b.updated),
            &b.machine,
            &b.id,
        ))
    });
}

/// `machine`'s rows: each saved session, and each job under way that the
/// saved list lacks yet, as a new session's before it saves or a
/// subagent's. A subagent's run that ended is left out.
pub(crate) fn rows(machine: &str, saved: &[SessionSummary], jobs: &Jobs) -> Vec<SessionRow> {
    let mut rows: BTreeMap<String, SessionRow> = saved
        .iter()
        .map(|session| {
            let row = SessionRow {
                machine: machine.to_owned(),
                id: session.id().as_str().to_owned(),
                title: session.title().map(str::to_owned),
                cwd: session.cwd().to_string_lossy().into_owned(),
                activity: Activity::Idle,
                updated: i64::try_from(session.updated_at()).unwrap_or(i64::MAX),
            };
            (row.id.clone(), row)
        })
        .collect();
    for job in &jobs.active {
        let activity = match job.activity() {
            JobActivity::Waiting => Activity::NeedsYou,
            JobActivity::Working
            | JobActivity::Asking
            | JobActivity::Background
            | JobActivity::Queued(_) => Activity::Working,
            JobActivity::Ended(_) => Activity::Idle,
        };
        let id = job.session().as_str();
        match rows.get_mut(id) {
            Some(row) => {
                row.activity = activity;
                row.updated = row.updated.max(job.updated());
                if row.title.is_none() {
                    row.title = job.title().map(str::to_owned);
                }
            }
            None if activity == Activity::Idle => {}
            None => {
                rows.insert(
                    id.to_owned(),
                    SessionRow {
                        machine: machine.to_owned(),
                        id: id.to_owned(),
                        title: job.title().map(str::to_owned),
                        cwd: job.cwd().to_string_lossy().into_owned(),
                        activity,
                        updated: job.updated(),
                    },
                );
            }
        }
    }
    rows.into_values().collect()
}

/// One machine's part of the list: its rows as last read, and why the
/// latest read failed, if it did.
#[derive(Debug, Default)]
pub(crate) struct MachineList {
    rows: Vec<SessionRow>,
    stale: Option<String>,
}

/// What a read changed of a [`MachineList`], for the app.
#[derive(Debug, PartialEq, Eq)]
pub(crate) struct ListRead {
    /// Whether its rows changed.
    pub(crate) rows: bool,
    /// Whether they are current now, when that changed.
    pub(crate) state: Option<ListState>,
}

impl MachineList {
    pub(crate) fn rows(&self) -> &[SessionRow] {
        &self.rows
    }

    /// Whether the latest read failed.
    pub(crate) fn is_stale(&self) -> bool {
        self.stale.is_some()
    }

    /// Takes a read: rows read replace the machine's, and a read that
    /// failed, why in rho's words, keeps them.
    pub(crate) fn read(&mut self, read: Result<Vec<SessionRow>, String>) -> ListRead {
        let (rows, failed) = match read {
            Ok(rows) => {
                let changed = self.rows != rows;
                self.rows = rows;
                (changed, None)
            }
            Err(message) => (false, Some(message)),
        };
        let state = (self.stale != failed).then(|| match &failed {
            None => ListState::Current,
            Some(message) => ListState::Stale {
                message: message.clone(),
            },
        });
        self.stale = failed;
        ListRead { rows, state }
    }
}

/// Follows the job list on `daemon`, with the saved sessions, and gives
/// `report` each read of `machine`'s rows, or why it failed, until the
/// connection ends.
pub(crate) async fn follow(
    daemon: &Daemon,
    machine: &str,
    report: impl Fn(Result<Vec<SessionRow>, String>),
) {
    let failed = |error: &DaemonError| report(Err(error.to_string()));
    let mut feed = loop {
        match daemon.follow_jobs().await {
            Ok(feed) => break feed,
            // The connection's loop says it ended.
            Err(DaemonError::Closed) => return,
            Err(error) => {
                failed(&error);
                sleep(Some(JOB_POLL)).await;
            }
        }
    };
    let mut saved = Saved::default();
    loop {
        let refused = match saved.read(machine, daemon, &mut feed).await {
            Ok(rows) => {
                report(Ok(rows));
                false
            }
            Err(DaemonError::Closed) => return,
            Err(error) => {
                failed(&error);
                true
            }
        };
        // A daemon that pushes is asked again only for the background work
        // it doesn't push; one that refused a read, or pushes nothing,
        // every [`JOB_POLL`], without pushes hurrying a refused read.
        let timer = if refused || !feed.is_pushed() {
            Some(JOB_POLL)
        } else {
            feed.awaits_background().then_some(AWAITED_POLL)
        };
        let woke = tokio::select! {
            changed = feed.changed(), if !refused => Some(changed),
            () = sleep(timer) => None,
        };
        match woke {
            Some(Err(_)) => return,
            Some(Ok(())) => {}
            None => feed.elapsed(),
        }
    }
}

/// Sleeps for `wait`, or forever.
async fn sleep(wait: Option<Duration>) {
    match wait {
        Some(wait) => tokio::time::sleep(wait).await,
        None => std::future::pending().await,
    }
}

/// The saved sessions as last listed, and the jobs under way then.
#[derive(Default)]
struct Saved {
    sessions: Vec<SessionSummary>,
    /// The sessions working when they were listed; none before the first.
    working: Option<BTreeSet<String>>,
}

impl Saved {
    /// Reads what is due of `feed`, and the saved sessions when the
    /// sessions at work changed, as a turn that started or ended may have
    /// saved one: `machine`'s rows. What failed stays due.
    async fn read(
        &mut self,
        machine: &str,
        daemon: &Daemon,
        feed: &mut JobFeed,
    ) -> Result<Vec<SessionRow>, DaemonError> {
        feed.refresh().await?;
        let jobs = feed.jobs();
        let working: BTreeSet<String> = jobs
            .active
            .iter()
            .map(|job| job.session().as_str().to_owned())
            .collect();
        if self.working.as_ref() != Some(&working) {
            self.sessions = daemon.list_sessions().await?;
            self.working = Some(working);
        }
        Ok(rows(machine, &self.sessions, &jobs))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(id: &str, activity: Activity, updated: i64) -> SessionRow {
        SessionRow {
            machine: "m".to_owned(),
            id: id.to_owned(),
            title: None,
            cwd: "/".to_owned(),
            activity,
            updated,
        }
    }

    /// Activity outranks recency, and recency orders within each.
    #[test]
    fn needs_you_then_working_then_newest() {
        let mut rows = vec![
            row("idle-new", Activity::Idle, 30),
            row("working", Activity::Working, 1),
            row("idle-old", Activity::Idle, 10),
            row("waits-old", Activity::NeedsYou, 2),
            row("waits-new", Activity::NeedsYou, 20),
        ];
        rank(&mut rows);
        let order: Vec<&str> = rows.iter().map(|row| row.id.as_str()).collect();
        assert_eq!(
            order,
            ["waits-new", "waits-old", "working", "idle-new", "idle-old"]
        );
    }

    /// A read that fails keeps the rows last read and says the list is
    /// stale, once; the next good read says it is current again.
    #[test]
    fn a_failed_read_keeps_the_rows_and_says_stale() {
        let mut list = MachineList::default();
        let rows = vec![row("s1", Activity::Working, 1)];
        assert_eq!(
            list.read(Ok(rows.clone())),
            ListRead {
                rows: true,
                state: None
            },
        );
        let stale = ListState::Stale {
            message: "the daemon refused".to_owned(),
        };
        for state in [Some(stale), None] {
            assert_eq!(
                list.read(Err("the daemon refused".to_owned())),
                ListRead { rows: false, state },
            );
            assert_eq!(list.rows(), rows, "not an empty list");
        }
        assert_eq!(
            list.read(Ok(rows)),
            ListRead {
                rows: false,
                state: Some(ListState::Current)
            },
        );
    }
}
