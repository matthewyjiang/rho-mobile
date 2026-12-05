//! The session list: every machine's saved sessions and the jobs under way
//! there, one row each, ranked for the phone.
//!
//! Interim: rho-ui's desktop ranks its sidebar with a richer, GUI-free
//! model (shelves, families of started sessions), which may move into
//! rho-ui-core; the Client would then expose that rather than [`rank`].

use std::{cmp::Reverse, collections::BTreeMap};

use rho_ui_core::{JobActivity, Jobs, SessionSummary};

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
}
