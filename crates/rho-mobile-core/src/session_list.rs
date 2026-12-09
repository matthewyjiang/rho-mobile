//! The session list: rho-ui-core's [`SessionList`], every machine's
//! sessions in one, fed from each daemon as rho-ui's desktop feeds its
//! sidebar, and laid out for the app as records ([`SessionListing`]): the
//! leads first, each over its card of requests and workstreams, then the
//! person's own sessions, with the sessions each started folded under it,
//! then the Snoozed and Settled shelves. A session's agents, as rho-ui's
//! desktop lists them in its Agents tab, come of the same list
//! ([`AgentsListing`]).
//!
//! Each connection follows its daemon's jobs ([`follow`]) as rho-ui-core's
//! `JobFeed` asks: refresh, list the saved sessions again when the
//! sessions at work changed, or when a mark changed, hand both over, then
//! wait as [`JobFeed::next_wait`] says. A read that fails keeps the list as last
//! read, says it is stale ([`ListState::Stale`]), and is tried again.

use std::{
    collections::{HashMap, HashSet},
    path::{Path, PathBuf},
    sync::Arc,
    time::{Instant, SystemTime, UNIX_EPOCH},
};

use rho_ui_core::{
    session_list::{Filter, JobSession, Named, SavedSession, SessionList},
    Kind, MachineId, NewSessionMark, SessionId, SessionKey, SessionMark, SessionSummary,
};

mod agents;
mod follow;
mod listing;
mod moves;

use agents::agents;
pub use agents::{AgentItem, AgentLine, AgentPart, AgentsListing, AgentsPart};
pub(crate) use follow::{follow, Freshness, Read};
use listing::listing;
pub use listing::{
    ListFold, ListItem, ListLine, ListRow, ListSection, ListToggle, Mark, MarkKind, SectionHeader,
    SessionListing,
};
pub use moves::{SessionMove, Snooze};

/// Every machine's sessions in rho-ui-core's [`SessionList`], with what
/// the app last saw of it.
#[derive(Debug, Default)]
pub(crate) struct Sessions {
    list: SessionList,
    workspaces: Workspaces,
    /// The machine the person keeps the list to, if any.
    only: Option<String>,
    shown: SessionListing,
    /// The agents of the sessions followed as last rebuilt, which can
    /// change while the listing doesn't: a worker's question it doesn't
    /// draw.
    agents_shown: HashMap<SessionKey, Option<AgentsListing>>,
}

impl Sessions {
    /// The listing as last rebuilt.
    pub(crate) fn listing(&self) -> &SessionListing {
        &self.shown
    }

    /// Takes a read of `machine`'s daemon, as rho-ui's desktop feeds its
    /// sidebar: what its children are and which sessions are Done, then
    /// its jobs, then its saved sessions.
    // rho-ui-core: making `JobSession`s of a daemon's `Jobs` and
    // `SavedSession`s of its `SessionSummary`s is rho-ui's (`sidebar.rs`
    // `set_jobs`, `set_saved`), restated here and below.
    pub(crate) fn read(&mut self, machine: &str, read: Read) {
        let machine = MachineId::from(machine);
        let key = |id: &SessionId| SessionKey::new(machine.clone(), id.clone());
        let Read { jobs, saved } = read;
        let children = jobs
            .children
            .iter()
            .map(|(id, child)| (key(id), child.clone()))
            .collect();
        self.list.set_children(&machine, children);
        let seen = jobs
            .seen
            .iter()
            .map(|(id, seen)| (key(id), *seen))
            .collect();
        self.list.set_seen(&machine, seen);
        let active = jobs
            .active
            .iter()
            .map(|job| JobSession {
                workspace: self.workspaces.index(&machine, job.cwd()),
                id: key(job.session()),
                cwd: job.cwd().to_path_buf(),
                title: job.title().map(Arc::from),
                activity: job.activity(),
                turn_elapsed: job.turn_elapsed(),
                parent: job.parent().map(key),
                runtime: job.runtime(),
                updated: job.updated(),
                asks: job.person_requests().to_vec(),
            })
            .collect();
        self.list
            .set_jobs(&machine, active, Instant::now(), now_unix());
        if let Some(saved) = saved {
            self.set_saved(&machine, saved);
        }
    }

    /// Replaces `machine`'s saved sessions with a fresh listing.
    fn set_saved(&mut self, machine: &MachineId, saved: Vec<SessionSummary>) {
        let key = |id: &SessionId| SessionKey::new(machine.clone(), id.clone());
        let saved = saved
            .into_iter()
            .map(|session| SavedSession {
                id: key(session.id()),
                workspace: self.workspaces.index(machine, session.cwd()),
                added: (session.added_dirs().iter())
                    .map(|dir| self.workspaces.index(machine, dir))
                    .collect(),
                cwd: session.cwd().to_path_buf(),
                title: session.title().map(Arc::from),
                updated: i64::try_from(session.updated_at()).unwrap_or(i64::MAX),
                mark: session.mark(),
                parent: session.parent().map(key),
                kind: session.agent().map_or(Kind::Session, Kind::of),
                runtime: session.runtime(),
                agent: session.agent().map(str::to_owned),
            })
            .collect();
        self.list.set_saved(machine, saved);
    }

    /// Drops every session of `machine`, removed from the app.
    pub(crate) fn remove_machine(&mut self, machine: &str) {
        self.list.remove_machine(&MachineId::from(machine));
    }

    /// Opens, folds or pages what `toggle` names.
    pub(crate) fn toggle(&mut self, toggle: &ListToggle) {
        match toggle {
            ListToggle::Leads => self.list.toggle_leads(),
            ListToggle::Fold { machine, session } => {
                self.list.toggle_fold(&session_key(machine, session));
            }
            ListToggle::Settled { machine, session } => {
                self.list.toggle_settled(&session_key(machine, session));
            }
            ListToggle::Shelf { shelf } => self.list.toggle(*shelf),
            ListToggle::More { shelf } => self.list.show_more(*shelf),
        }
    }

    /// The marks that make `step` of session `id` of `machine` now, each
    /// for a session of its machine ([`moves::marks`]), which the list
    /// shows at once, until the daemon's next listing says what it saved.
    pub(crate) fn mark(
        &mut self,
        machine: &str,
        id: &str,
        step: SessionMove,
    ) -> Vec<(SessionId, NewSessionMark)> {
        let now = u64::try_from(now_unix()).unwrap_or(0);
        let marks = moves::marks(&self.list, &session_key(machine, id), step, now);
        for (id, mark) in &marks {
            if let Some(shown) = SessionMark::stamped(mark, now) {
                self.list.set_mark(id, shown);
            }
        }
        marks
            .into_iter()
            .map(|(key, mark)| (key.id, mark))
            .collect()
    }

    /// Session `session` of `machine`'s agents, as of the last rebuild;
    /// `None` for one with none to list (see `agents.rs`).
    pub(crate) fn agents(&self, machine: &str, session: &str) -> Option<AgentsListing> {
        agents(
            &self.list,
            self.workspaces.named(),
            &session_key(machine, session),
        )
    }

    /// Searches for `query` from the next rebuild: titles, and the names
    /// of the projects sessions work in.
    pub(crate) fn search(&mut self, query: &str) {
        self.list.set_query(query);
    }

    /// Keeps the list to `machine`'s sessions, or with `None`, every
    /// machine's, from the next rebuild.
    pub(crate) fn keep_to(&mut self, machine: Option<String>) {
        self.only = machine;
    }

    /// Rebuilds the list of `machines`, every machine the app has, and
    /// returns the listing if it changed, or the agents of a session in
    /// `followed` did since they were last sent; one followed no more
    /// sends nothing.
    pub(crate) fn rebuild<'m>(
        &mut self,
        machines: impl IntoIterator<Item = &'m str>,
        followed: &HashSet<SessionKey>,
    ) -> Option<SessionListing> {
        let mut filter = Filter::default();
        if let Some(only) = &self.only {
            let machines: Vec<MachineId> = machines.into_iter().map(MachineId::from).collect();
            filter.only_machine(&MachineId::from(only.as_str()), &machines);
        }
        self.list.set_filter(filter);
        // rho-ui-core: the pull requests a session's agent watches, and
        // their states for a workstream's rollup, are read by rho-ui's
        // desktop (`pull_requests.rs`, `PullRequests::mark`); the phone
        // reads none yet.
        let named = self.workspaces.named();
        self.list.rebuild(now_unix(), &HashSet::new(), named);
        let listing = listing(&self.list, named);
        self.agents_shown.retain(|key, _| followed.contains(key));
        let agents: HashMap<_, _> = (followed.iter())
            .map(|key| (key.clone(), agents(&self.list, named, key)))
            .collect();
        if listing == self.shown && agents == self.agents_shown {
            return None;
        }
        self.shown = listing.clone();
        self.agents_shown = agents;
        Some(listing)
    }
}

/// The folders sessions work in, each with an index the list keys by, as
/// rho-ui's `Workspaces` gives them.
#[derive(Debug, Default)]
struct Workspaces(Vec<Workspace>);

#[derive(Debug)]
struct Workspace {
    machine: MachineId,
    path: PathBuf,
    /// Its folder's name, which names its project.
    name: String,
}

impl Workspaces {
    /// The index of folder `path` on `machine`, added if new.
    fn index(&mut self, machine: &MachineId, path: &Path) -> usize {
        let known = |workspace: &Workspace| workspace.machine == *machine && workspace.path == path;
        if let Some(ix) = self.0.iter().position(known) {
            return ix;
        }
        let name = path
            .file_name()
            .map_or_else(|| path.to_string_lossy(), |name| name.to_string_lossy());
        self.0.push(Workspace {
            machine: machine.clone(),
            path: path.to_path_buf(),
            name: name.into_owned(),
        });
        self.0.len() - 1
    }

    // rho-ui-core: the workspaces and the projects they name are rho-ui's
    // (`workspaces.rs`, `project_stack::session_workspaces`, `distinct`),
    // which read each folder's repository: there, a worktree is named by
    // its repository and a scratch folder names no project. The phone
    // names each by its folder.
    /// The names and folders of the projects a session of a kind works in,
    /// by its own folder and its added directories, as rho-ui's
    /// `project_stack::session_workspaces` finds them: a lead's own folder
    /// is in no project, and its projects are its added directories.
    // rho-ui-core: a plain session's added directories name its projects
    // only where they are the person's own (rho-ui's `Projects`), which
    // the phone doesn't know, so they name none here.
    fn named<'a>(&'a self) -> impl Fn(Kind, Option<usize>, &[usize]) -> Named<'a> + Copy + 'a {
        move |kind: Kind, own: Option<usize>, added: &[usize]| {
            let own = own.filter(|_| kind != Kind::Lead);
            let added = if kind == Kind::Lead { added } else { &[] };
            own.into_iter()
                .chain(added.iter().copied())
                .filter_map(|ix| self.0.get(ix))
                .map(|workspace| (workspace.name.as_str(), workspace.path.as_path()))
                .collect()
        }
    }
}

/// The time now, in Unix seconds.
fn now_unix() -> i64 {
    let since = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default();
    i64::try_from(since.as_secs()).unwrap_or(i64::MAX)
}

/// Session `session` of `machine`, as rho-ui-core keys it.
pub(crate) fn session_key(machine: &str, session: &str) -> SessionKey {
    SessionKey::new(MachineId::from(machine), SessionId::from(session))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A lead's own folder names no project; its added directories do. A
    /// plain session is named by its own folder alone.
    #[test]
    fn a_lead_is_named_by_its_projects() {
        let mut workspaces = Workspaces::default();
        let machine = MachineId::from("devbox");
        let home = workspaces.index(&machine, Path::new("/home/m/.rho/leads/ship"));
        let ui = workspaces.index(&machine, Path::new("/home/m/rho-ui"));
        let core = workspaces.index(&machine, Path::new("/home/m/rho"));
        assert_eq!(workspaces.index(&machine, Path::new("/home/m/rho-ui")), ui);
        let naming = workspaces.named();
        let names = |kind: Kind, own: Option<usize>, added: &[usize]| {
            naming(kind, own, added)
                .into_iter()
                .map(|(name, _)| name)
                .collect::<Vec<_>>()
        };
        assert_eq!(
            names(Kind::Lead, Some(home), &[ui, core]),
            ["rho-ui", "rho"]
        );
        assert_eq!(names(Kind::Session, Some(ui), &[core]), ["rho-ui"]);
    }
}
