//! The [`Client`]: every machine the app connects to, their sessions, and
//! one stream of what changes ([`Client::next_event`]).
//!
//! Its background work, each machine's connection (`link.rs`) and job
//! list, runs on a runtime of its own, one worker thread, so the app needs
//! no Rust executor: every method is a plain future that any executor can
//! poll, Swift's included, or a plain function.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    fmt,
    future::Future,
    sync::{Arc, Mutex, MutexGuard, Weak},
    time::Duration,
};

use rho_ui_core::{
    Answer, BridgeAddress, BridgeTarget, Continuity, Cursor, Daemon, DaemonEvent, DaemonTarget,
    Detached, Form, Prompt, Session, SessionId, TurnInstant,
};
use tokio::{
    sync::{mpsc, Mutex as AsyncMutex, Notify},
    task::JoinHandle,
};

use crate::{
    event::{ClientError, ClientEvent, ConnectionState, DetachReason, ListState, Resume},
    link::{self, Command},
    lock,
    session_list::{
        self, session_key, AgentsListing, Freshness, ListToggle, Read, SessionListing, SessionMove,
        Sessions,
    },
    snapshot::InputPrompt,
    timeline::{SessionTimeline, TurnState},
    transcript::Transcript,
};

/// A machine to connect to: its daemon's WebSocket bridge, and the token
/// the app keeps for it. `Debug` leaves the token out, and Swift describes
/// one by it (`"\(machine)"`); only reflection, as `dump`, shows the token.
#[derive(Clone, PartialEq, Eq, uniffi::Record)]
#[uniffi::export(Debug)]
pub struct Machine {
    /// The app's own name for it, unique within the client: events and
    /// rows name the machine by it.
    pub id: String,
    /// The bridge's address, such as `wss://devbox.tailnet.ts.net/ws`.
    pub address: String,
    /// The bridge's token, `rho_daemon_` and 64 hex digits.
    pub token: String,
}

impl fmt::Debug for Machine {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Machine")
            .field("id", &self.id)
            .field("address", &self.address)
            .finish_non_exhaustive()
    }
}

/// One prompt's name, which makes sending it again safe: the daemon starts
/// no second turn for a prompt whose key is that of the session's latest
/// turn. Make one per prompt, and send it with every try of that prompt,
/// as after a connection that closed before the daemon answered. An object
/// rather than a record: rho-ui-core's key is opaque, and the app only
/// holds it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Object)]
pub struct PromptKey(rho_ui_core::PromptKey);

#[uniffi::export]
impl PromptKey {
    /// A key no other prompt has.
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self(rho_ui_core::PromptKey::generate())
    }
}

impl Default for PromptKey {
    fn default() -> Self {
        Self::new()
    }
}

/// An answer to an [`InputPrompt`]. `Debug` leaves a secret out, and Swift
/// describes one by it; only reflection, as `dump`, shows the secret.
#[derive(Clone, PartialEq, Eq, uniffi::Enum)]
#[uniffi::export(Debug)]
pub enum InputReply {
    /// One of an [`crate::InputForm::Choices`]' options, by its ID, with
    /// the text typed in its box, which a denial gives as its reason and a
    /// plan approval as its feedback.
    Choice {
        /// The option's [`crate::InputOption::id`].
        id: String,
        /// The text typed, or empty.
        text: String,
    },
    /// An [`crate::InputForm::Questions`]' answers: the values each
    /// question's answer sends, by question ID.
    Questions {
        /// The answers.
        answers: HashMap<String, Vec<String>>,
    },
    /// An [`crate::InputForm::Secret`]'s value.
    Secret {
        /// The secret.
        value: String,
    },
    /// Turns down a questionnaire or a secret.
    Decline,
}

impl fmt::Debug for InputReply {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Choice { id, .. } => f
                .debug_struct("Choice")
                .field("id", id)
                .finish_non_exhaustive(),
            Self::Questions { answers } => f
                .debug_struct("Questions")
                .field("answers", answers)
                .finish(),
            Self::Secret { .. } => f.write_str("Secret([redacted])"),
            Self::Decline => f.write_str("Decline"),
        }
    }
}

/// Every machine the app connects to, and what their sessions do.
#[derive(uniffi::Object)]
pub struct Client {
    inner: Arc<Inner>,
    events: AsyncMutex<mpsc::UnboundedReceiver<ClientEvent>>,
    /// Shut down without waiting when the client goes.
    runtime: Option<tokio::runtime::Runtime>,
}

impl fmt::Debug for Client {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Client")
            .field(
                "machines",
                &lock(&self.inner.machines)
                    .entries
                    .keys()
                    .collect::<Vec<_>>(),
            )
            .finish_non_exhaustive()
    }
}

// The app holds the client from any thread, and across awaits.
const _: () = {
    const fn assert_send_sync<T: Send + Sync>() {}
    assert_send_sync::<Client>();
    assert_send_sync::<ClientEvent>();
    assert_send_sync::<Machine>();
    assert_send_sync::<PromptKey>();
    assert_send_sync::<InputReply>();
};

#[uniffi::export]
impl Client {
    /// A client connected to nothing yet.
    ///
    /// # Panics
    ///
    /// If the OS refuses this process a thread.
    #[uniffi::constructor]
    pub fn new() -> Self {
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(1)
            .thread_name("rho-mobile-client")
            .enable_time()
            .build()
            .expect("the OS lets this process start a thread");
        let (sender, events) = mpsc::unbounded_channel();
        let inner = Arc::new(Inner {
            handle: runtime.handle().clone(),
            machines: Mutex::new(Machines {
                events: Events(sender),
                entries: BTreeMap::new(),
                sessions: Sessions::default(),
            }),
            timing: Mutex::new(link::Timing::default()),
        });
        runtime.spawn(tick(Arc::downgrade(&inner)));
        Self {
            inner,
            events: AsyncMutex::new(events),
            runtime: Some(runtime),
        }
    }

    /// Connects to `machine`, and keeps it connected: it is dialed again
    /// whenever its connection drops, until [`Self::remove`]. A machine
    /// already of that ID is replaced. Its connection's state, and then its
    /// sessions, come as events.
    ///
    /// # Errors
    ///
    /// [`ClientError::InvalidAddress`] or [`ClientError::InvalidToken`];
    /// nothing is dialed then.
    pub fn connect(&self, machine: &Machine) -> Result<(), ClientError> {
        let address = BridgeAddress::parse(&machine.address).map_err(|message| {
            ClientError::InvalidAddress {
                message: message.to_owned(),
            }
        })?;
        let token = machine
            .token
            .parse()
            .map_err(|_| ClientError::InvalidToken)?;
        self.connect_target(&machine.id, BridgeTarget::with_token(address, token));
        Ok(())
    }

    /// Disconnects machine `id` and forgets it, with its sessions.
    pub fn remove(&self, id: &str) {
        // Bound first, so the machines lock is released before retiring.
        let removed = lock(&self.inner.machines).remove(id);
        if let Some(link) = removed {
            link.retire();
        }
    }

    /// The next change, in the order they happened. One loop in the app
    /// awaits it.
    pub async fn next_event(&self) -> ClientEvent {
        let mut events = self.events.lock().await;
        match events.recv().await {
            Some(event) => event,
            // The client holds the sender, so this never ends.
            None => std::future::pending().await,
        }
    }

    /// The session list as it stands, every machine's.
    pub fn sessions(&self) -> SessionListing {
        lock(&self.inner.machines).sessions.listing().clone()
    }

    /// Session `session` of `machine`'s agents, as rho-ui's desktop lists
    /// them in its Agents tab: a lead's whole tree, workers and all, or
    /// another session's children. `None` for a session the desktop offers
    /// no Agents tab for: no lead, and it started nothing. Read them as you
    /// attach the session ([`Self::attach`]); from then until
    /// [`Self::detach`], a change comes as [`ClientEvent::SessionsChanged`],
    /// though the list may show none: ask again on each.
    pub fn agents(&self, machine: &str, session: &str) -> Option<AgentsListing> {
        lock(&self.inner.machines).sessions.agents(machine, session)
    }

    /// Opens, folds or pages what `toggle` names in the session list, which
    /// comes again as [`ClientEvent::SessionsChanged`]. The folds last as
    /// long as the client.
    pub fn toggle(&self, toggle: &ListToggle) {
        self.inner.change_list(|sessions| sessions.toggle(toggle));
    }

    /// Keeps the session list to the sessions whose title, or a project
    /// they work in, holds `query`; empty searches for nothing.
    pub fn search(&self, query: &str) {
        self.inner.change_list(|sessions| sessions.search(query));
    }

    /// Keeps the session list to machine `machine`'s sessions, or with
    /// `None`, lists every machine's. The app owns the choice: it lasts
    /// until the app makes another, the machine's removal included.
    pub fn filter(&self, machine: Option<String>) {
        self.inner.change_list(|sessions| sessions.keep_to(machine));
    }

    /// Moves session `session` of `machine` as `to` says, one of its row's
    /// [`crate::ListRow::moves`], and its family with it: the list shows
    /// the move at once, and the session's daemon keeps it, so every client
    /// shows the same. Once the daemon took the marks, or refused one, its
    /// sessions are listed again, which replaces what the list showed with
    /// what it saved. A second move right after may show undone for a
    /// moment, until the listing after it lands.
    ///
    /// # Errors
    ///
    /// If the machine isn't connected, or the daemon refuses, as one from
    /// before session marks does: the list shows the sessions as the
    /// daemon has them.
    pub async fn move_session(
        &self,
        machine: &str,
        session: &str,
        to: SessionMove,
    ) -> Result<(), ClientError> {
        let link = self.inner.machine(machine)?;
        let daemon = link.daemon(machine)?;
        let marks = self
            .inner
            .change_list(|sessions| sessions.mark(machine, session, to));
        let mut marked = Ok(());
        for (id, mark) in marks {
            marked = daemon.mark_session(&id, mark).await;
            if marked.is_err() {
                break;
            }
        }
        // As rho-ui's desktop does, whatever the marks came to.
        link.relist.notify_one();
        marked.map_err(ClientError::from)
    }

    /// Dials every machine again at once, as the app does when it comes to
    /// the foreground: each connection that gets through attaches the open
    /// sessions again from their cursors, then reads the session list
    /// afresh. A machine whose connecting failed is tried again too.
    pub fn resume_now(&self) {
        for machine in self.inner.machines() {
            let _ = machine.commands.send(Command::ResumeNow);
        }
    }

    /// Closes every connection, as the app does when it goes to the
    /// background, and dials nothing until [`Self::resume_now`].
    pub fn suspend(&self) {
        for machine in self.inner.machines() {
            let _ = machine.commands.send(Command::Suspend);
        }
    }

    /// Follows session `session` of `machine`: its timeline comes as
    /// [`ClientEvent::TimelineReplaced`] once the daemon has replayed it,
    /// then changes as [`ClientEvent::TimelineChanged`] and the like. It stays
    /// followed across reconnects until [`Self::detach`].
    ///
    /// # Errors
    ///
    /// If the machine isn't connected, or the daemon refuses: the session
    /// isn't followed then.
    pub async fn attach(&self, machine: &str, session: &str) -> Result<(), ClientError> {
        let link = self.inner.machine(machine)?;
        let daemon = link.state().follow(machine, session)?;
        // A change since the app read its agents, before this follow,
        // comes now.
        lock(&self.inner.machines).emit_list();
        let attached = link.attach(&daemon, session, None).await;
        if attached.is_err() {
            link.state().sessions.remove(session);
        }
        attached
    }

    /// Stops following `session`. The session, and any turn it runs, stay
    /// in the daemon.
    ///
    /// # Errors
    ///
    /// If the daemon refuses; the session is forgotten here anyway.
    pub async fn detach(&self, machine: &str, session: &str) -> Result<(), ClientError> {
        let link = self.inner.machine(machine)?;
        link.state().sessions.remove(session);
        let Ok(daemon) = link.daemon(machine) else {
            return Ok(());
        };
        daemon.detach(&SessionId::from(session)).await?;
        Ok(())
    }

    /// An attached session's timeline: its rows and turns as the events
    /// last told them, each row as its entries stand now, with its turn's
    /// state as last told and the requests open now. Until the first
    /// attach's replay catches up it has no rows; while a later attach
    /// replays, it keeps the rows the session showed before, and the turn
    /// that ran shows the daemon's time so far, as rho-ui's desktop does.
    ///
    /// # Errors
    ///
    /// [`ClientError::NotAttached`].
    pub fn timeline(&self, machine: &str, session: &str) -> Result<SessionTimeline, ClientError> {
        let link = self.inner.machine(machine)?;
        let mut state = link.state();
        let open = state.open(session)?;
        Ok(open.timeline())
    }

    /// Sends `text` as a prompt to `session`, named `key`. Returns once its
    /// turn began; the turn streams as events. Send it again with the same
    /// key after [`ClientError::Closed`], once connected again.
    ///
    /// # Errors
    ///
    /// [`ClientError::Busy`] when a turn runs (steer it instead), or as the
    /// daemon refuses.
    pub async fn prompt(
        &self,
        machine: &str,
        session: &str,
        text: &str,
        key: &PromptKey,
    ) -> Result<(), ClientError> {
        let link = self.inner.machine(machine)?;
        let daemon = link.daemon(machine)?;
        let id = SessionId::from(session);
        let turn = daemon.prompt(&id, &Prompt::from(text), &key.0).await?;
        if let Some((events, open)) = link.state().session(session) {
            open.session.turn_began(&turn);
            note_changes(events, machine, session, open);
        }
        Ok(())
    }

    /// Adds `text` to the running turn of `session`, which reads it at its
    /// next model request.
    ///
    /// # Errors
    ///
    /// [`ClientError::Busy`] when no turn takes it, or as the daemon
    /// refuses.
    pub async fn steer(&self, machine: &str, session: &str, text: &str) -> Result<(), ClientError> {
        let link = self.inner.machine(machine)?;
        let daemon = link.daemon(machine)?;
        let prompt = Prompt::from(text);
        let steer = daemon.steer(&SessionId::from(session), &prompt).await?;
        if let Some(open) = link.state().sessions.get_mut(session) {
            open.session.steer_sent(steer, prompt);
        }
        Ok(())
    }

    /// Stops `session`'s running turn, if any.
    ///
    /// # Errors
    ///
    /// As the daemon refuses.
    pub async fn stop(&self, machine: &str, session: &str) -> Result<(), ClientError> {
        let daemon = self.daemon(machine)?;
        daemon.cancel(&SessionId::from(session)).await?;
        Ok(())
    }

    /// Answers request `input` of attached `session` with `reply`. A
    /// request another client answered first counts as answered.
    ///
    /// # Errors
    ///
    /// [`ClientError::UnknownInput`] for a request the session doesn't have
    /// open, [`ClientError::InvalidAnswer`] for a reply its form doesn't
    /// take, or as the daemon refuses: the request stays open then.
    pub async fn answer(
        &self,
        machine: &str,
        session: &str,
        input: u64,
        reply: InputReply,
    ) -> Result<(), ClientError> {
        let link = self.inner.machine(machine)?;
        let daemon = link.daemon(machine)?;
        let (id, answer) = {
            let mut state = link.state();
            let open = state.open(session)?;
            let request = open
                .request(input)
                .ok_or(ClientError::UnknownInput { input })?;
            (request.id(), answer_for(request.form(), reply)?)
        };
        daemon
            .answer(&SessionId::from(session), id, &answer)
            .await?;
        if let Some((events, open)) = link.state().session(session) {
            if open.session.close_input(id).is_some() {
                note_changes(events, machine, session, open);
            }
        }
        Ok(())
    }
}

/// What UniFFI doesn't export: a test's hooks, and the dialing they share
/// with [`Client::connect`].
impl Client {
    /// As [`Self::connect`], to a bridge target a test built, such as one
    /// with a quick heartbeat.
    #[cfg(feature = "test-support")]
    pub fn connect_bridge(&self, id: &str, target: BridgeTarget) {
        self.connect_target(id, target);
    }

    /// Changes how long a redial waits between tries, and how long a first
    /// connect keeps trying: for tests.
    #[cfg(feature = "test-support")]
    pub fn set_timing(&self, redial_wait: std::time::Duration, first_connect: std::time::Duration) {
        *lock(&self.inner.timing) = link::Timing {
            redial_wait,
            first_connect,
        };
    }

    fn connect_target(&self, id: &str, target: BridgeTarget) {
        let (commands, received) = mpsc::unbounded_channel();
        let mut machines = lock(&self.inner.machines);
        // One step, so two connects of one ID can't both keep a machine.
        let replaced = machines.remove(id);
        let machine = Arc::new(MachineLink {
            id: id.to_owned(),
            target: DaemonTarget::Bridge(target),
            commands,
            task: Mutex::new(None),
            relist: Notify::new(),
            state: Mutex::new(LinkState::new(machines.link_events())),
        });
        let task = self.inner.spawn(link::drive(
            Arc::clone(&self.inner),
            Arc::clone(&machine),
            received,
        ));
        *lock(&machine.task) = Some(task);
        machines.entries.insert(
            id.to_owned(),
            Entry {
                link: machine,
                freshness: Freshness::default(),
            },
        );
        drop(machines);
        if let Some(link) = replaced {
            link.retire();
        }
    }
}

impl Client {
    /// Machine `id`'s connection, for a call to its daemon.
    pub(crate) fn daemon(&self, id: &str) -> Result<Daemon, ClientError> {
        self.inner.machine(id)?.daemon(id)
    }
}

impl Default for Client {
    fn default() -> Self {
        Self::new()
    }
}

impl Drop for Client {
    fn drop(&mut self) {
        for machine in self.inner.machines() {
            if let Some(task) = lock(&machine.task).take() {
                task.abort();
            }
        }
        if let Some(runtime) = self.runtime.take() {
            runtime.shutdown_background();
        }
    }
}

/// `reply` as an answer to a request of `form`.
fn answer_for(form: &Form, reply: InputReply) -> Result<Answer, ClientError> {
    let invalid = |message: &str| ClientError::InvalidAnswer {
        message: message.to_owned(),
    };
    match (form, reply) {
        (Form::Choices { choices, .. }, InputReply::Choice { id, text }) => choices
            .iter()
            .find(|choice| choice.id() == id)
            .map(|choice| choice.answer(&text))
            .ok_or_else(|| invalid("the request offers no such choice")),
        (Form::Questions(_), InputReply::Questions { answers }) => {
            Ok(Answer::questions(answers.into_iter().collect()))
        }
        (Form::Questions(questions), InputReply::Decline) => Ok(questions.decline.answer("")),
        (Form::Secret { .. }, InputReply::Secret { value }) => {
            Answer::secret(&value).ok_or_else(|| invalid("the secret is empty"))
        }
        (Form::Secret { decline, .. }, InputReply::Decline) => Ok(decline.answer("")),
        (Form::Unsupported, _) => Err(invalid("answer it on the desktop")),
        _ => Err(invalid("the request isn't answered that way")),
    }
}

/// How often the session list is rebuilt with nothing read: shelves place
/// sessions by how long they have been quiet and when a snooze wakes, so
/// time alone moves them.
// rho-ui-core: rho-ui's sidebar keeps this tick (`sidebar.rs` `TICK`).
const LIST_TICK: Duration = Duration::from_secs(30);

/// Rebuilds the session list every [`LIST_TICK`], as long as the client
/// lasts, sending it when time moved a session.
async fn tick(inner: Weak<Inner>) {
    loop {
        tokio::time::sleep(LIST_TICK).await;
        let Some(inner) = inner.upgrade() else { return };
        lock(&inner.machines).emit_list();
    }
}

/// What the client's background work shares.
pub(crate) struct Inner {
    handle: tokio::runtime::Handle,
    machines: Mutex<Machines>,
    pub(crate) timing: Mutex<link::Timing>,
}

/// Where the app's events go. Each lock's data holds one, and an event is
/// sent only through the data the lock guards, while it is held: two
/// producers can't send what they saw in another order than they saw it.
/// The channel never blocks.
struct Events(mpsc::UnboundedSender<ClientEvent>);

impl Events {
    fn send(&self, event: ClientEvent) {
        let _ = self.0.send(event);
    }
}

/// Every machine, and the session list of all of them, whose events go
/// out under this lock. Taken before a machine's own state lock, never
/// while that is held.
struct Machines {
    events: Events,
    entries: BTreeMap<String, Entry>,
    sessions: Sessions,
}

/// One machine, and whether its part of the session list is current.
struct Entry {
    link: Arc<MachineLink>,
    freshness: Freshness,
}

impl Machines {
    /// Forgets machine `id`, with its sessions, and tells the app what that
    /// changes of the list. Its link tells the app nothing more;
    /// [`MachineLink::retire`] it once this lock is released.
    fn remove(&mut self, id: &str) -> Option<Arc<MachineLink>> {
        let Entry { link, freshness } = self.entries.remove(id)?;
        link.silence();
        if freshness.is_stale() {
            // A machine of this ID connected again starts afresh.
            self.events.send(ClientEvent::SessionListState {
                machine: id.to_owned(),
                state: ListState::Current,
            });
        }
        self.sessions.remove_machine(id);
        self.emit_list();
        Some(link)
    }

    /// Where a new machine's own events go, in order with these.
    fn link_events(&self) -> Events {
        Events(self.events.0.clone())
    }

    /// Rebuilds the list, and sends it whole if it changed, or a followed
    /// session's agents did.
    fn emit_list(&mut self) {
        // Each link's open sessions, taken under the Machines lock as the
        // lock order allows: the only record of what is followed.
        let mut followed = HashSet::new();
        for (machine, entry) in &self.entries {
            let state = entry.link.state();
            followed.extend(state.sessions.keys().map(|id| session_key(machine, id)));
        }
        let machines = self.entries.keys().map(String::as_str);
        if let Some(list) = self.sessions.rebuild(machines, &followed) {
            self.events.send(ClientEvent::SessionsChanged { list });
        }
    }
}

impl Inner {
    pub(crate) fn spawn<F>(&self, future: F) -> JoinHandle<()>
    where
        F: Future<Output = ()> + Send + 'static,
    {
        self.handle.spawn(future)
    }

    fn machines(&self) -> Vec<Arc<MachineLink>> {
        lock(&self.machines)
            .entries
            .values()
            .map(|entry| Arc::clone(&entry.link))
            .collect()
    }

    /// Changes the session list with `change`, sends it if that changed
    /// what it shows, and returns what `change` did.
    fn change_list<T>(&self, change: impl FnOnce(&mut Sessions) -> T) -> T {
        let mut machines = lock(&self.machines);
        let changed = change(&mut machines.sessions);
        machines.emit_list();
        changed
    }

    fn machine(&self, id: &str) -> Result<Arc<MachineLink>, ClientError> {
        lock(&self.machines)
            .entries
            .get(id)
            .map(|entry| Arc::clone(&entry.link))
            .ok_or_else(|| ClientError::UnknownMachine {
                machine: id.to_owned(),
            })
    }

    /// Takes a read of `machine`'s daemon, or why it failed, which keeps
    /// the list as last read, and tells the app what changed. Nothing, for
    /// a machine removed or replaced meanwhile.
    fn list_read(&self, machine: &Arc<MachineLink>, read: Result<Read, String>) {
        let mut machines = lock(&self.machines);
        let Some(entry) = machines
            .entries
            .get_mut(&machine.id)
            .filter(|entry| Arc::ptr_eq(&entry.link, machine))
        else {
            return;
        };
        let failed = read.as_ref().err().cloned();
        if let Some(state) = entry.freshness.read(failed) {
            machines.events.send(ClientEvent::SessionListState {
                machine: machine.id.clone(),
                state,
            });
        }
        if let Ok(read) = read {
            machines.sessions.read(&machine.id, read);
            machines.emit_list();
        }
    }
}

/// One machine: how to reach it, and what its connection knows.
pub(crate) struct MachineLink {
    id: String,
    pub(crate) target: DaemonTarget,
    commands: mpsc::UnboundedSender<Command>,
    task: Mutex<Option<JoinHandle<()>>>,
    /// Lists the machine's saved sessions again, through its connection's
    /// follow loop ([`session_list::follow`]), which alone reads them.
    relist: Notify,
    state: Mutex<LinkState>,
}

/// What a machine's connection knows, whose events go out under its lock.
struct LinkState {
    events: Events,
    /// The machine was removed: a connection task still finishing its
    /// last step tells the app nothing, and keeps no daemon.
    gone: bool,
    connection: Option<ConnectionState>,
    daemon: Option<Daemon>,
    sessions: BTreeMap<String, Open>,
}

impl LinkState {
    fn new(events: Events) -> Self {
        Self {
            events,
            gone: false,
            connection: None,
            daemon: None,
            sessions: BTreeMap::new(),
        }
    }

    /// Opens `session` to follow on the connection, which it returns. Not
    /// on a machine removed meanwhile, which tells the app nothing more.
    fn follow(&mut self, machine: &str, session: &str) -> Result<Daemon, ClientError> {
        if self.gone {
            return Err(ClientError::UnknownMachine {
                machine: machine.to_owned(),
            });
        }
        let daemon = self
            .daemon
            .clone()
            .ok_or_else(|| ClientError::NotConnected {
                machine: machine.to_owned(),
            })?;
        let open = Open::new(session);
        self.sessions.insert(session.to_owned(), open);
        Ok(daemon)
    }

    /// Open `session`, with where its events go, which may be sent only
    /// while this is held.
    fn session(&mut self, session: &str) -> Option<(&Events, &mut Open)> {
        let open = self.sessions.get_mut(session)?;
        Some((&self.events, open))
    }

    fn open(&mut self, session: &str) -> Result<&mut Open, ClientError> {
        self.sessions
            .get_mut(session)
            .ok_or_else(|| ClientError::NotAttached {
                session: session.to_owned(),
            })
    }
}

impl MachineLink {
    fn state(&self) -> MutexGuard<'_, LinkState> {
        lock(&self.state)
    }

    /// Has the machine, once removed, tell the app nothing more: a
    /// connection task still finishing its last step, or an attach
    /// answered meanwhile, finds it gone.
    fn silence(&self) {
        let mut state = self.state();
        state.gone = true;
        state.sessions.clear();
    }

    /// Ends a silenced machine's connection task and closes its connection.
    fn retire(&self) {
        if let Some(task) = lock(&self.task).take() {
            task.abort();
        }
        let daemon = self.state().daemon.take();
        if let Some(daemon) = daemon {
            daemon.close();
        }
    }

    fn daemon(&self, id: &str) -> Result<Daemon, ClientError> {
        self.state()
            .daemon
            .clone()
            .ok_or_else(|| ClientError::NotConnected {
                machine: id.to_owned(),
            })
    }

    pub(crate) fn set_state(&self, state: ConnectionState) {
        let mut held = self.state();
        self.set_connection(&mut held, state);
    }

    fn set_connection(&self, held: &mut LinkState, state: ConnectionState) {
        if held.gone || held.connection.as_ref() == Some(&state) {
            return;
        }
        held.connection = Some(state.clone());
        held.events.send(ClientEvent::Connection {
            machine: self.id.clone(),
            state,
        });
    }

    /// Takes `daemon` as the connection, says it is connected, and returns
    /// the sessions open now, each with its cursor, for [`Self::resync`].
    /// One lock does all, so a session the app attaches meanwhile is
    /// either here or attached by the app on this connection, never both.
    pub(crate) fn connected(&self, daemon: Daemon) -> Vec<(String, Option<Cursor>)> {
        let mut state = self.state();
        if state.gone {
            daemon.close();
            return Vec::new();
        }
        state.daemon = Some(daemon);
        self.set_connection(&mut state, ConnectionState::Connected);
        state
            .sessions
            .iter()
            .map(|(id, open)| (id.clone(), open.cursor.clone()))
            .collect()
    }

    /// The connection ended: each open session holds its events until it
    /// is attached again.
    pub(crate) fn disconnected(&self) {
        let mut state = self.state();
        state.daemon = None;
        for open in state.sessions.values_mut() {
            open.cursor = open.session.reattach();
        }
    }

    /// A connection that got through: the open sessions follow again, each
    /// from its cursor, then the session list is read afresh and followed.
    /// The attaches are sent first, so their replays come before the
    /// list's answer.
    pub(crate) async fn resync(
        inner: Arc<Inner>,
        machine: Arc<Self>,
        daemon: Daemon,
        open: Vec<(String, Option<Cursor>)>,
    ) {
        let attaches = open.into_iter().map(|(id, cursor)| {
            let (machine, daemon) = (&machine, &daemon);
            async move { machine.reattach(daemon, &id, cursor).await }
        });
        futures::future::join(
            futures::future::join_all(attaches),
            session_list::follow(&daemon, &machine.relist, |read| {
                inner.list_read(&machine, read);
            }),
        )
        .await;
    }

    /// Follows `session`, from `cursor` if it has one.
    async fn attach(
        &self,
        daemon: &Daemon,
        session: &str,
        cursor: Option<Cursor>,
    ) -> Result<(), ClientError> {
        let attached = daemon
            .attach(&SessionId::from(session), cursor.as_ref())
            .await?;
        let elapsed = attached.turn_elapsed();
        let mut state = self.state();
        let Some((events, open)) = state.session(session) else {
            return Ok(());
        };
        let continuity = open.session.attached(attached);
        open.resume = Some(match continuity {
            Continuity::Kept if cursor.is_some() => Resume::Tail,
            // A first attach, or one the daemon replayed whole.
            Continuity::Kept | Continuity::Replaced { .. } => Resume::Reset,
        });
        open.transcript
            .attached(elapsed, TurnInstant::now(), continuity);
        note_changes(events, &self.id, session, open);
        Ok(())
    }

    /// Follows an open `session` again, from `cursor`, as the app asked
    /// before. One the daemon won't follow is forgotten, and the app told
    /// why; one whose connection closed first is attached again by the
    /// next.
    async fn reattach(&self, daemon: &Daemon, session: &str, cursor: Option<Cursor>) {
        let Err(error) = self.attach(daemon, session, cursor).await else {
            return;
        };
        if error != ClientError::Closed {
            let message = error.to_string();
            self.forget(&mut self.state(), session, DetachReason::Failed { message });
        }
    }

    /// Forgets open `session`, if it still is, and tells the app why.
    fn forget(&self, state: &mut LinkState, session: &str, reason: DetachReason) {
        if state.sessions.remove(session).is_some() {
            state.events.send(ClientEvent::SessionDetached {
                machine: self.id.clone(),
                session: session.to_owned(),
                reason,
            });
        }
    }

    /// Routes one of the daemon's events to the session it is for.
    pub(crate) fn route(self: &Arc<Self>, inner: &Arc<Inner>, daemon: &Daemon, event: DaemonEvent) {
        match event {
            DaemonEvent::Update { session, update } => {
                // Its mark changed: the machine's sessions are listed again,
                // as rho-ui's desktop does, as whoever marked it may have
                // marked the sessions it started, which nothing here
                // follows.
                if update.mark_changed().is_some() {
                    self.relist.notify_one();
                }
                let id = session.as_str();
                let mut state = self.state();
                let Some((events, open)) = state.session(id) else {
                    return;
                };
                if let Some(index) = open.session.apply(update) {
                    open.transcript.touch(index);
                }
                note_changes(events, &self.id, id, open);
            }
            DaemonEvent::Detached { session, reason } => match reason {
                Detached::Behind => {
                    let cursor = {
                        let mut state = self.state();
                        let Some(open) = state.sessions.get_mut(session.as_str()) else {
                            return;
                        };
                        open.session.reattach()
                    };
                    let (machine, daemon) = (Arc::clone(self), daemon.clone());
                    inner.spawn(async move {
                        machine.reattach(&daemon, session.as_str(), cursor).await;
                    });
                }
                Detached::Deleted => {
                    self.forget(&mut self.state(), session.as_str(), DetachReason::Deleted);
                }
                // The connection closes next, and a redial attaches it
                // again; or nothing more follows an observed session.
                Detached::Restarting | Detached::Stopping | Detached::Unloaded => {}
            },
            // Not the phone's: settings, logins, and the link's state,
            // which the connection's loop reads itself.
            _ => {}
        }
    }
}

/// Tells the app what changed in open `session` of `machine`, once an
/// attach's replay caught up: its whole timeline after the attach, then
/// the rows and turns that changed, its turn's state, and its requests.
/// Under the machine's state lock, which holds `open`.
fn note_changes(events: &Events, machine: &str, session: &str, open: &mut Open) {
    if open.session.is_attaching() || open.session.is_replaying() {
        return;
    }
    let changed = open.transcript.sync(&mut open.session, TurnInstant::now());
    let state = open.transcript.state(&open.session);
    if let Some(resume) = open.resume.take() {
        let timeline = open
            .transcript
            .whole(&open.session, open.inputs(), state.clone());
        open.shown_state = Some(state);
        open.shown_inputs = timeline.inputs.iter().map(|input| input.id).collect();
        events.send(ClientEvent::TimelineReplaced {
            machine: machine.to_owned(),
            session: session.to_owned(),
            resume,
            timeline,
        });
        return;
    }
    if let Some(changed) = changed {
        events.send(ClientEvent::TimelineChanged {
            machine: machine.to_owned(),
            session: session.to_owned(),
            change: open.transcript.change(&open.session, changed),
        });
    }
    if open.shown_state.as_ref() != Some(&state) {
        open.shown_state = Some(state.clone());
        events.send(ClientEvent::TurnChanged {
            machine: machine.to_owned(),
            session: session.to_owned(),
            state,
        });
    }
    let inputs = open.inputs();
    let now: BTreeSet<u64> = inputs.iter().map(|input| input.id).collect();
    for input in inputs {
        if !open.shown_inputs.contains(&input.id) {
            events.send(ClientEvent::InputAsked {
                machine: machine.to_owned(),
                session: session.to_owned(),
                input,
            });
        }
    }
    for gone in open.shown_inputs.difference(&now) {
        events.send(ClientEvent::InputResolved {
            machine: machine.to_owned(),
            session: session.to_owned(),
            input: *gone,
        });
    }
    open.shown_inputs = now;
}

/// A session the app follows.
struct Open {
    session: Session,
    /// Its rows and turns.
    transcript: Transcript,
    /// Where its events left off when the connection ended.
    cursor: Option<Cursor>,
    /// Set by an attach's answer until the replay caught up, which shows
    /// the whole timeline, with what the daemon sent again.
    resume: Option<Resume>,
    /// What the app was last told.
    shown_state: Option<TurnState>,
    shown_inputs: BTreeSet<u64>,
}

impl Open {
    fn new(session: &str) -> Self {
        Self {
            session: Session::new(SessionId::from(session)),
            transcript: Transcript::default(),
            cursor: None,
            resume: None,
            shown_state: None,
            shown_inputs: BTreeSet::new(),
        }
    }

    fn inputs(&self) -> Vec<InputPrompt> {
        self.session.inputs().iter().map(InputPrompt::of).collect()
    }

    /// The open request the daemon numbered `id`. Found by reading each
    /// open request's id, not by making a `rho_ui_core::InputId` of `id`: the app
    /// may only answer what the session has open.
    fn request(&self, id: u64) -> Option<&rho_ui_core::InputRequest> {
        self.session
            .inputs()
            .iter()
            .find(|request| request.id().as_u64() == id)
    }

    /// The timeline as the app was last told it.
    fn timeline(&self) -> SessionTimeline {
        let state = self.shown_state.clone().unwrap_or(TurnState::Idle);
        self.transcript.whole(&self.session, self.inputs(), state)
    }
}
