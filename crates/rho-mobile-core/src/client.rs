//! The [`Client`]: every machine the app connects to, their sessions, and
//! one stream of what changes ([`Client::next_event`]).
//!
//! Its background work, each machine's connection (`link.rs`) and job
//! list, runs on a runtime of its own, one worker thread, so the app needs
//! no Rust executor: every method is a plain future that any executor can
//! poll, Swift's included, or a plain function.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap},
    fmt,
    future::Future,
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex, MutexGuard, PoisonError,
    },
};

use rho_ui_core::{
    Answer, BridgeAddress, BridgeTarget, Continuity, Cursor, Daemon, DaemonEvent, DaemonTarget,
    Detached, Form, InputId, Prompt, Session, SessionId, SessionSummary,
};
use tokio::{
    sync::{mpsc, Mutex as AsyncMutex},
    task::JoinHandle,
};

use crate::{
    event::{ClientError, ClientEvent, ConnectionState, Resume},
    link::{self, Command},
    session_list::{self, SessionRow},
    snapshot::{InputPrompt, Transcript, TranscriptEntry, TurnState},
};

/// A machine to connect to: its daemon's WebSocket bridge, and the token
/// the app keeps for it. `Debug` leaves the token out.
#[derive(Clone, PartialEq, Eq, uniffi::Record)]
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

/// An answer to an [`InputPrompt`]. `Debug` leaves a secret out.
#[derive(Clone, PartialEq, Eq, uniffi::Enum)]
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
                &lock(&self.inner.machines).keys().collect::<Vec<_>>(),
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
            events: sender,
            machines: Mutex::default(),
            next_input: AtomicU64::new(1),
            timing: Mutex::new(link::Timing::default()),
        });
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
        let Some(machine) = lock(&self.inner.machines).remove(id) else {
            return;
        };
        if let Some(task) = lock(&machine.task).take() {
            task.abort();
        }
        if let Some(daemon) = lock(&machine.state).daemon.take() {
            daemon.close();
        }
        self.inner.emit_rows();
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

    /// The session list as it stands, every machine's, ranked.
    pub fn sessions(&self) -> Vec<SessionRow> {
        self.inner.rows()
    }

    /// Dials every machine again at once, as the app does when it comes to
    /// the foreground: each connection that gets through attaches the open
    /// sessions again from their cursors, then reads the session list
    /// afresh. A machine that refused is tried again too.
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

    /// Follows session `session` of `machine`: its transcript comes as
    /// [`ClientEvent::TranscriptReplaced`] once the daemon has replayed it,
    /// then changes as [`ClientEvent::EntryChanged`] and the like. It stays
    /// followed across reconnects until [`Self::detach`].
    ///
    /// # Errors
    ///
    /// If the machine isn't connected, or the daemon refuses: the session
    /// isn't followed then.
    pub async fn attach(&self, machine: &str, session: &str) -> Result<(), ClientError> {
        let link = self.inner.machine(machine)?;
        let daemon = link.daemon(machine)?;
        link.state()
            .sessions
            .insert(session.to_owned(), Open::new(session));
        let attached = link.attach(&self.inner, &daemon, session, None).await;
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

    /// An attached session's transcript as it stands.
    ///
    /// # Errors
    ///
    /// [`ClientError::NotAttached`].
    pub fn transcript(&self, machine: &str, session: &str) -> Result<Transcript, ClientError> {
        let link = self.inner.machine(machine)?;
        let mut state = link.state();
        let open = state.open(session)?;
        Ok(open.transcript(&self.inner))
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
        if let Some(open) = link.state().sessions.get_mut(session) {
            open.session.turn_began(&turn);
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
        let link = self.inner.machine(machine)?;
        let daemon = link.daemon(machine)?;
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
            let (id, request) = open
                .request(input)
                .ok_or(ClientError::UnknownInput { input })?;
            (id, answer_for(request.form(), reply)?)
        };
        daemon
            .answer(&SessionId::from(session), id, &answer)
            .await?;
        let closed = link
            .state()
            .sessions
            .get_mut(session)
            .is_some_and(|open| open.session.close_input(id).is_some());
        if closed {
            link.note_changes(&self.inner, session);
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
        self.remove(id);
        let (commands, received) = mpsc::unbounded_channel();
        let machine = Arc::new(MachineLink {
            id: id.to_owned(),
            target: DaemonTarget::Bridge(target),
            commands,
            task: Mutex::new(None),
            state: Mutex::new(LinkState::default()),
        });
        lock(&self.inner.machines).insert(id.to_owned(), Arc::clone(&machine));
        let task = self.inner.spawn(link::drive(
            Arc::clone(&self.inner),
            Arc::clone(&machine),
            received,
        ));
        *lock(&machine.task) = Some(task);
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

/// What the client's background work shares.
pub(crate) struct Inner {
    handle: tokio::runtime::Handle,
    events: mpsc::UnboundedSender<ClientEvent>,
    machines: Mutex<BTreeMap<String, Arc<MachineLink>>>,
    /// Numbers each open request the app is shown, across sessions.
    next_input: AtomicU64,
    pub(crate) timing: Mutex<link::Timing>,
}

impl Inner {
    pub(crate) fn spawn<F>(&self, future: F) -> JoinHandle<()>
    where
        F: Future<Output = ()> + Send + 'static,
    {
        self.handle.spawn(future)
    }

    fn emit(&self, event: ClientEvent) {
        let _ = self.events.send(event);
    }

    fn machines(&self) -> Vec<Arc<MachineLink>> {
        lock(&self.machines).values().cloned().collect()
    }

    fn machine(&self, id: &str) -> Result<Arc<MachineLink>, ClientError> {
        lock(&self.machines)
            .get(id)
            .cloned()
            .ok_or_else(|| ClientError::UnknownMachine {
                machine: id.to_owned(),
            })
    }

    fn rows(&self) -> Vec<SessionRow> {
        let mut rows: Vec<SessionRow> = self
            .machines()
            .iter()
            .flat_map(|machine| machine.state().rows.clone())
            .collect();
        session_list::rank(&mut rows);
        rows
    }

    fn emit_rows(&self) {
        self.emit(ClientEvent::SessionsChanged { rows: self.rows() });
    }
}

/// One machine: how to reach it, and what its connection knows.
pub(crate) struct MachineLink {
    id: String,
    pub(crate) target: DaemonTarget,
    commands: mpsc::UnboundedSender<Command>,
    task: Mutex<Option<JoinHandle<()>>>,
    state: Mutex<LinkState>,
}

#[derive(Default)]
struct LinkState {
    connection: Option<ConnectionState>,
    daemon: Option<Daemon>,
    rows: Vec<SessionRow>,
    sessions: BTreeMap<String, Open>,
}

impl LinkState {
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

    fn daemon(&self, id: &str) -> Result<Daemon, ClientError> {
        self.state()
            .daemon
            .clone()
            .ok_or_else(|| ClientError::NotConnected {
                machine: id.to_owned(),
            })
    }

    pub(crate) fn set_state(&self, inner: &Inner, state: ConnectionState) {
        {
            let mut held = self.state();
            if held.connection.as_ref() == Some(&state) {
                return;
            }
            held.connection = Some(state.clone());
        }
        inner.emit(ClientEvent::Connection {
            machine: self.id.clone(),
            state,
        });
    }

    /// Takes `daemon` as the connection, and returns the sessions open now,
    /// each with its cursor, for [`Self::resync`]. One lock does both, so
    /// a session the app attaches meanwhile is either here or attached by
    /// the app on this connection, never both.
    pub(crate) fn connected(&self, daemon: Daemon) -> Vec<(String, Option<Cursor>)> {
        let mut state = self.state();
        state.daemon = Some(daemon);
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
            let (inner, machine, daemon) = (&inner, &machine, &daemon);
            async move {
                let _ = machine.attach(inner, daemon, &id, cursor).await;
            }
        });
        futures::future::join(
            futures::future::join_all(attaches),
            machine.follow_jobs(&inner, &daemon),
        )
        .await;
    }

    /// Follows `session`, from `cursor` if it has one.
    async fn attach(
        &self,
        inner: &Inner,
        daemon: &Daemon,
        session: &str,
        cursor: Option<Cursor>,
    ) -> Result<(), ClientError> {
        let attached = daemon
            .attach(&SessionId::from(session), cursor.as_ref())
            .await?;
        {
            let mut state = self.state();
            let Some(open) = state.sessions.get_mut(session) else {
                return Ok(());
            };
            let continuity = open.session.attached(attached);
            open.resume = Some(match continuity {
                Continuity::Kept if cursor.is_some() => Resume::Tail,
                // A first attach, or one the daemon replayed whole.
                Continuity::Kept | Continuity::Replaced { .. } => Resume::Reset,
            });
        }
        self.note_changes(inner, session);
        Ok(())
    }

    /// Follows the job list on `daemon`, with the saved sessions, and keeps
    /// this machine's rows current, until the connection ends.
    async fn follow_jobs(&self, inner: &Inner, daemon: &Daemon) {
        let Ok(mut feed) = daemon.follow_jobs().await else {
            return;
        };
        let mut saved: Vec<SessionSummary> = daemon.list_sessions().await.unwrap_or_default();
        let mut working: Option<BTreeSet<String>> = None;
        loop {
            if feed.refresh().await.is_err() {
                return;
            }
            let jobs = feed.jobs();
            let now: BTreeSet<String> = jobs
                .active
                .iter()
                .map(|job| job.session().as_str().to_owned())
                .collect();
            // A turn that started or ended may have saved a session.
            if working.as_ref().is_some_and(|was| *was != now) {
                if let Ok(listed) = daemon.list_sessions().await {
                    saved = listed;
                }
            }
            working = Some(now);
            let rows = session_list::rows(&self.id, &saved, &jobs);
            let changed = {
                let mut state = self.state();
                let changed = state.rows != rows;
                state.rows = rows;
                changed
            };
            if changed {
                inner.emit_rows();
            }
            if feed.changed().await.is_err() {
                return;
            }
        }
    }

    /// Routes one of the daemon's events to the session it is for.
    pub(crate) fn route(self: &Arc<Self>, inner: &Arc<Inner>, daemon: &Daemon, event: DaemonEvent) {
        match event {
            DaemonEvent::Update { session, update } => {
                let id = session.as_str();
                let applied = {
                    let mut state = self.state();
                    let Some(open) = state.sessions.get_mut(id) else {
                        return;
                    };
                    let index = open.session.apply(update);
                    let removed = open.session.take_removed();
                    if removed.is_some() {
                        // Shown again whole, as after a reattach.
                        open.replaced = true;
                    }
                    index
                };
                self.note_entry(inner, id, applied);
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
                    let (shared, machine, daemon) =
                        (Arc::clone(inner), Arc::clone(self), daemon.clone());
                    inner.spawn(async move {
                        let _ = machine
                            .attach(&shared, &daemon, session.as_str(), cursor)
                            .await;
                    });
                }
                Detached::Deleted => {
                    self.state().sessions.remove(session.as_str());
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

    /// Tells the app what applying an event to `session` changed: entry
    /// `index`, if any, and its turn and requests.
    fn note_entry(&self, inner: &Inner, session: &str, index: Option<usize>) {
        let entry = {
            let mut state = self.state();
            let Some(open) = state.sessions.get_mut(session) else {
                return;
            };
            if open.resume.is_some() || open.replaced || open.session.is_replaying() {
                None
            } else {
                index.and_then(|index| {
                    let entry = open.session.entries().get(index)?;
                    Some((index, TranscriptEntry::of(entry)))
                })
            }
        };
        if let Some((index, entry)) = entry {
            inner.emit(ClientEvent::EntryChanged {
                machine: self.id.clone(),
                session: session.to_owned(),
                index: u64::try_from(index).unwrap_or(u64::MAX),
                entry,
            });
        }
        self.note_changes(inner, session);
    }

    /// Tells the app what changed in `session` beside its entries: its
    /// whole transcript once a replay caught up, its turn's state, and its
    /// requests.
    fn note_changes(&self, inner: &Inner, session: &str) {
        let mut events = Vec::new();
        {
            let mut state = self.state();
            let Some(open) = state.sessions.get_mut(session) else {
                return;
            };
            if open.session.is_attaching() || open.session.is_replaying() {
                return;
            }
            let whole = open.resume.take();
            if whole.is_some() || std::mem::take(&mut open.replaced) {
                let transcript = open.transcript(inner);
                open.shown_state = Some(transcript.state.clone());
                open.shown_inputs = transcript.inputs.iter().map(|input| input.id).collect();
                events.push(ClientEvent::TranscriptReplaced {
                    machine: self.id.clone(),
                    session: session.to_owned(),
                    resume: whole.unwrap_or(Resume::Reset),
                    transcript,
                });
            } else {
                let turn = TurnState::of(open.session.state());
                if open.shown_state.as_ref() != Some(&turn) {
                    open.shown_state = Some(turn.clone());
                    events.push(ClientEvent::TurnChanged {
                        machine: self.id.clone(),
                        session: session.to_owned(),
                        state: turn,
                    });
                }
                let inputs = open.inputs(inner);
                let now: BTreeSet<u64> = inputs.iter().map(|input| input.id).collect();
                for input in inputs {
                    if !open.shown_inputs.contains(&input.id) {
                        events.push(ClientEvent::InputAsked {
                            machine: self.id.clone(),
                            session: session.to_owned(),
                            input,
                        });
                    }
                }
                for gone in open.shown_inputs.difference(&now) {
                    events.push(ClientEvent::InputResolved {
                        machine: self.id.clone(),
                        session: session.to_owned(),
                        input: *gone,
                    });
                }
                open.shown_inputs = now;
            }
        }
        for event in events {
            inner.emit(event);
        }
    }
}

/// A session the app follows.
struct Open {
    session: Session,
    /// Where its events left off when the connection ended.
    cursor: Option<Cursor>,
    /// Set by an attach's answer until the replay caught up, which shows
    /// the whole transcript, with what the daemon sent again.
    resume: Option<Resume>,
    /// The daemon rewrote entries already shown: show it whole.
    replaced: bool,
    /// Each open request's number for the app, as first shown.
    numbers: Vec<(InputId, u64)>,
    /// What the app was last told.
    shown_state: Option<TurnState>,
    shown_inputs: BTreeSet<u64>,
}

impl Open {
    fn new(session: &str) -> Self {
        Self {
            session: Session::new(SessionId::from(session)),
            cursor: None,
            resume: None,
            replaced: false,
            numbers: Vec::new(),
            shown_state: None,
            shown_inputs: BTreeSet::new(),
        }
    }

    /// Request `id`'s number, numbering it now if it has none.
    fn number(&mut self, inner: &Inner, id: InputId) -> u64 {
        if let Some((_, number)) = self.numbers.iter().find(|(known, _)| *known == id) {
            return *number;
        }
        let number = inner.next_input.fetch_add(1, Ordering::Relaxed);
        self.numbers.push((id, number));
        number
    }

    fn inputs(&mut self, inner: &Inner) -> Vec<InputPrompt> {
        let requests: Vec<_> = self.session.inputs().to_vec();
        let open: Vec<InputId> = requests.iter().map(rho_ui_core::InputRequest::id).collect();
        self.numbers.retain(|(id, _)| open.contains(id));
        requests
            .iter()
            .map(|request| InputPrompt::of(self.number(inner, request.id()), request))
            .collect()
    }

    /// The open request the app numbered `number`.
    fn request(&self, number: u64) -> Option<(InputId, &rho_ui_core::InputRequest)> {
        let (id, _) = self.numbers.iter().find(|(_, known)| *known == number)?;
        let request = self
            .session
            .inputs()
            .iter()
            .find(|request| request.id() == *id)?;
        Some((*id, request))
    }

    fn transcript(&mut self, inner: &Inner) -> Transcript {
        Transcript {
            entries: self
                .session
                .entries()
                .iter()
                .map(TranscriptEntry::of)
                .collect(),
            inputs: self.inputs(inner),
            state: TurnState::of(self.session.state()),
        }
    }
}

/// `mutex`'s value, even after a panic elsewhere left it poisoned: each
/// holder leaves it whole.
fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}
