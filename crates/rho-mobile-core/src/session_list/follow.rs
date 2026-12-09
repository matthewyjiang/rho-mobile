//! Following one machine's daemon for the session list, as rho-ui's
//! desktop follows it for its sidebar (`app/jobs.rs`): its jobs as
//! rho-ui-core's `JobFeed` says, refreshed when it pushes a change or its
//! timer runs out ([`JobFeed::next_wait`]), and its saved sessions again
//! whenever the sessions at work change, as a turn that started or ended
//! may have saved one, or when asked, as after a mark changed.

use std::{collections::BTreeSet, time::Duration};

use rho_ui_core::{Daemon, DaemonError, FeedWait, JobFeed, Jobs, SessionId, SessionSummary};
use tokio::sync::Notify;

use crate::event::ListState;

/// What one read of a machine's daemon says: its jobs, and its saved
/// sessions when they were listed again.
pub(crate) struct Read {
    pub(super) jobs: Jobs,
    pub(super) saved: Option<Vec<SessionSummary>>,
}

/// Whether a machine's part of the list is as its daemon has it: why its
/// latest read failed, if it did.
#[derive(Debug, Default)]
pub(crate) struct Freshness(Option<String>);

impl Freshness {
    /// Whether the latest read failed.
    pub(crate) fn is_stale(&self) -> bool {
        self.0.is_some()
    }

    /// Takes how a read went: `None` if it was read, else why it failed,
    /// in rho's words. Returns the list's state when that changed.
    pub(crate) fn read(&mut self, failed: Option<String>) -> Option<ListState> {
        if self.0 == failed {
            return None;
        }
        self.0.clone_from(&failed);
        Some(match failed {
            None => ListState::Current,
            Some(message) => ListState::Stale { message },
        })
    }
}

/// Follows the job list on `daemon`, with the saved sessions, and gives
/// `report` each read, or why it failed, until the connection ends. Each
/// note on `relist` lists the saved sessions again at once, as after a
/// mark changed, however many came meanwhile.
pub(crate) async fn follow(
    daemon: &Daemon,
    relist: &Notify,
    report: impl Fn(Result<Read, String>),
) {
    let mut feed = loop {
        match daemon.follow_jobs().await {
            Ok(feed) => break feed,
            // The connection's loop says it ended.
            Err(DaemonError::Closed) => return,
            Err(error) => {
                report(Err(error.to_string()));
                tokio::time::sleep(JobFeed::POLL).await;
            }
        }
    };
    // The sessions at work when the saved ones were last listed; none
    // before the first listing.
    let mut working = None;
    loop {
        let read = read(daemon, &mut feed, &mut working).await;
        let wait = feed.next_wait(&read);
        match read {
            Ok(read) => report(Ok(read)),
            Err(DaemonError::Closed) => return,
            Err(error) => report(Err(error.to_string())),
        }
        let woke = match wait {
            FeedWait::Timer(wait) => tokio::select! {
                () = tokio::time::sleep(wait) => Woke::Timer,
                () = relist.notified() => Woke::Relist,
            },
            FeedWait::Changed(timer) => tokio::select! {
                changed = feed.changed() => if changed.is_ok() { Woke::Changed } else { Woke::Closed },
                () = sleep(timer) => Woke::Timer,
                () = relist.notified() => Woke::Relist,
            },
        };
        match woke {
            Woke::Closed => return,
            Woke::Changed => {}
            Woke::Timer => feed.elapsed(),
            // A relist restarts the wait, so what its timer would have
            // made due is due now too.
            Woke::Relist => {
                feed.elapsed();
                working = None;
            }
        }
    }
}

/// What ended a wait between reads.
enum Woke {
    /// The daemon pushed a change.
    Changed,
    /// The feed closed with the connection.
    Closed,
    /// The feed's timer ran out.
    Timer,
    /// The saved sessions are to be listed again.
    Relist,
}

/// Reads what is due of `feed`, and the saved sessions when the sessions
/// at work changed since `working`, as a turn that started or ended may
/// have saved one. What failed stays due. A mark changed on a session the
/// phone doesn't follow waits for the next of these, as on the desktop.
async fn read(
    daemon: &Daemon,
    feed: &mut JobFeed,
    working: &mut Option<BTreeSet<SessionId>>,
) -> Result<Read, DaemonError> {
    feed.refresh().await?;
    let jobs = feed.jobs();
    let now: BTreeSet<SessionId> = (jobs.active.iter())
        .map(|job| job.session().clone())
        .collect();
    let saved = if working.as_ref() == Some(&now) {
        None
    } else {
        let saved = daemon.list_sessions().await?;
        *working = Some(now);
        Some(saved)
    };
    Ok(Read { jobs, saved })
}

/// Sleeps for `wait`, or forever.
async fn sleep(wait: Option<Duration>) {
    match wait {
        Some(wait) => tokio::time::sleep(wait).await,
        None => std::future::pending().await,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A read that fails says the list is stale, once, and the next good
    /// read says it is current again.
    #[test]
    fn a_failed_read_says_stale_once() {
        let mut freshness = Freshness::default();
        assert_eq!(freshness.read(None), None, "a machine starts current");
        let refused = || Some("the daemon refused".to_owned());
        assert_eq!(
            freshness.read(refused()),
            Some(ListState::Stale {
                message: "the daemon refused".to_owned()
            }),
        );
        assert_eq!(freshness.read(refused()), None);
        assert!(freshness.is_stale());
        assert_eq!(freshness.read(None), Some(ListState::Current));
    }
}
