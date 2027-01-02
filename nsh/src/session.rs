use nsh_core::prelude::*;
use rho_mobile_core::{
    AgentsListing, BotChatActivity, BotChatRow, Client, ClientError, ClientEvent, DetachReason,
    InputPrompt, InputReply, Messaging, PromptKey, SessionTimeline, SessionWriter, TimelinePage,
    TimelineRow, TurnState, took_text,
};
use std::{collections::HashMap, sync::Arc};

#[derive(Default)]
struct Watchers {
    rows: HashMap<i64, Vec<Signal<u64>>>,
    chat: HashMap<i64, Vec<Signal<u64>>>,
}

impl Watchers {
    fn watch(&mut self, chat: bool, key: i64, rev: Signal<u64>) {
        let map = if chat { &mut self.chat } else { &mut self.rows };
        let list = map.entry(key).or_default();
        if !list.contains(&rev) {
            list.push(rev);
        }
    }

    fn unwatch(&mut self, chat: bool, key: i64, rev: Signal<u64>) {
        let map = if chat { &mut self.chat } else { &mut self.rows };
        if let Some(list) = map.get_mut(&key) {
            list.retain(|s| *s != rev && untracked(|| s.try_get().is_some()));
            if list.is_empty() {
                map.remove(&key);
            }
        }
    }

    fn notify_key(&mut self, chat: bool, key: i64) {
        let map = if chat { &mut self.chat } else { &mut self.rows };
        if let Some(list) = map.get_mut(&key) {
            list.retain(|sig| {
                untracked(|| sig.try_get()).is_some_and(|n| sig.try_set(n.wrapping_add(1)))
            });
            if list.is_empty() {
                map.remove(&key);
            }
        }
    }

    fn notify_range(&mut self, chat: bool, keys: std::ops::Range<i64>) {
        for key in keys {
            self.notify_key(chat, key);
        }
    }
}

struct Store {
    timeline: Option<SessionTimeline>,
    first: i64,
    chat_first: i64,
}

#[derive(Clone, Copy)]
struct Internal {
    detached: Signal<bool>,
    first: Signal<i64>,
    chat_first: Signal<i64>,
    client: Signal<Arc<Client>>,
    target: Signal<(String, String)>,
    retry: Signal<Option<(String, PromptKey)>>,
    store: Stored<Store>,
    watchers: Stored<Watchers>,
    has_timeline: Signal<bool>,
    row_count: Signal<usize>,
    chat_count: Signal<usize>,
    has_bot_chat: Signal<bool>,
    turn_state: Signal<TurnState>,
    writer: Signal<SessionWriter>,
    epoch: Signal<u64>,
}

#[derive(Clone, Copy)]
pub struct Open {
    pub timeline: Signal<Option<SessionTimeline>>,
    pub draft: Signal<String>,
    pub messaging: Signal<Messaging>,
    pub settings: Signal<Option<rho_mobile_core::SessionSettings>>,
    pub replay: Signal<u64>,
    pub surfaces: Signal<HashMap<String, String>>,
    pub inputs: Signal<Vec<InputPrompt>>,
    pub error: Signal<String>,
    pub busy: Signal<bool>,
    pub arrivals: Signal<crate::transcript::Arrivals>,
    pub details: Signal<bool>,
    inner: Stored<Internal>,
}

impl PartialEq for Open {
    fn eq(&self, other: &Self) -> bool {
        self.timeline == other.timeline
    }
}

fn has_turn_footer(state: &TurnState) -> bool {
    matches!(
        state,
        TurnState::Failed { .. } | TurnState::Cancelled | TurnState::NotRestored { .. }
    )
}

pub(crate) fn chat_footer_state(
    t: &SessionTimeline,
    chat: &rho_mobile_core::BotChat,
) -> Option<ChatFooter> {
    if chat.shows_cut(&t.state) {
        return None;
    }
    match &t.state {
        TurnState::Failed { message } => Some(ChatFooter::Failed(message.clone())),
        TurnState::NotRestored { message } => Some(ChatFooter::NotRestored(message.clone())),
        TurnState::Cancelled => Some(ChatFooter::Stopped),
        _ => chat.activity.map(ChatFooter::Activity),
    }
}

#[derive(Clone, PartialEq)]
pub(crate) enum ChatFooter {
    Activity(BotChatActivity),
    Failed(String),
    NotRestored(String),
    Stopped,
}

fn row_count_for(t: &SessionTimeline) -> usize {
    t.rows.len() + usize::from(has_turn_footer(&t.state))
}

fn chat_count_for(t: &SessionTimeline) -> usize {
    match &t.bot_chat {
        Some(chat) => chat.rows.len() + usize::from(chat_footer_state(t, chat).is_some()),
        None => 0,
    }
}

impl Open {
    pub fn new(client: Signal<Arc<Client>>, machine: String, id: String) -> Self {
        Self {
            timeline: signal(None),
            draft: signal(String::new()),
            messaging: signal(Messaging::Unknown),
            settings: signal(None),
            replay: signal(0),
            surfaces: signal(Default::default()),
            inputs: signal(Vec::new()),
            error: signal(String::new()),
            busy: signal(false),
            arrivals: signal_with(Default::default(), SignalEquals::Never),
            details: signal(false),
            inner: stored(Internal {
                detached: signal(false),
                first: signal(0),
                chat_first: signal(0),
                client,
                target: signal((machine, id)),
                retry: signal(None),
                store: stored(Store {
                    timeline: None,
                    first: 0,
                    chat_first: 0,
                }),
                watchers: stored(Watchers::default()),
                has_timeline: signal(false),
                row_count: signal(0),
                chat_count: signal(0),
                has_bot_chat: signal(false),
                turn_state: signal(TurnState::Idle),
                writer: signal(SessionWriter::Person),
                epoch: signal(0),
            }),
        }
    }
    fn inner(self) -> Internal {
        self.inner.with(|i| *i)
    }
    pub(crate) fn matches(self, machine: &str, id: &str) -> bool {
        self.inner().target.with(|(m, i)| m == machine && i == id)
    }
    pub(crate) fn client(self) -> Signal<Arc<Client>> {
        self.inner().client
    }
    pub(crate) fn agents(self) -> Option<AgentsListing> {
        let inner = self.inner();
        let (m, id) = inner.target.get_untracked();
        inner.client.get_untracked().agents(&m, &id)
    }
    pub(crate) fn has_bot_chat(self) -> bool {
        self.inner().has_bot_chat.get()
    }
    pub(crate) fn count(self, details: bool) -> usize {
        let inner = self.inner();
        if !details && inner.has_bot_chat.get() {
            inner.chat_count.get()
        } else {
            inner.row_count.get()
        }
    }
    pub(crate) fn first_key(self, details: bool) -> i64 {
        let inner = self.inner();
        if !details && inner.has_bot_chat.get() {
            inner.chat_first.get()
        } else {
            inner.first.get()
        }
    }
    pub(crate) fn epoch(self) -> u64 {
        self.inner().epoch.get()
    }
    pub(crate) fn writer(self) -> SessionWriter {
        self.inner().writer.get()
    }
    pub(crate) fn is_detached(self) -> bool {
        self.inner().detached.get()
    }
    pub(crate) fn is_not_restored(self) -> bool {
        matches!(self.inner().turn_state.get(), TurnState::NotRestored { .. })
    }
    pub(crate) fn is_streaming_key(self, key: i64, details: bool) -> bool {
        let inner = self.inner();
        if !matches!(inner.turn_state.get(), TurnState::Running { .. }) {
            return false;
        }
        // Subscribe to row/chat count while running so if a new row (e.g. a
        // tool call) appends after an Agent row, the earlier row finalizes its
        // streaming Markdown immediately. Chunks on the same row keep count
        // constant so this does not re-fire during streaming tokens.
        let _ = self.count(details);
        inner.store.with(|store| {
            let Some(t) = &store.timeline else {
                return false;
            };
            if !details && let Some(chat) = &t.bot_chat {
                let Ok(index) = usize::try_from(key - store.chat_first) else {
                    return false;
                };
                return index + 1 == chat.rows.len()
                    && matches!(chat.rows.get(index), Some(BotChatRow::Post { .. }));
            }
            let Ok(index) = usize::try_from(key - store.first) else {
                return false;
            };
            index + 1 == t.rows.len()
                && matches!(t.rows.get(index), Some(TimelineRow::Agent { .. }))
        })
    }
    pub(crate) fn watch_row(self, chat: bool, key: i64, rev: Signal<u64>) {
        self.inner().watchers.with(|w| w.watch(chat, key, rev));
    }
    pub(crate) fn unwatch_row(self, chat: bool, key: i64, rev: Signal<u64>) {
        let _ = self
            .inner
            .try_with(|inner| inner.watchers.try_with(|w| w.unwatch(chat, key, rev)));
    }
    pub(crate) fn with_row<R>(
        self,
        key: i64,
        details: bool,
        f: impl FnOnce(Option<&SessionTimeline>, Option<usize>) -> R,
    ) -> R {
        self.inner().store.with(|store| {
            let Some(t) = store.timeline.as_ref() else {
                return f(None, None);
            };
            let base = if !details && t.bot_chat.is_some() {
                store.chat_first
            } else {
                store.first
            };
            let index = usize::try_from(key - base).ok();
            f(Some(t), index)
        })
    }
    pub(crate) fn took_at(t: &SessionTimeline, row: usize) -> Option<String> {
        let row = u32::try_from(row).ok()?;
        let turn = t
            .turns
            .iter()
            .find(|turn| (turn.rows.start..turn.rows.end).contains(&row))?;
        turn.took.map(took_text)
    }
    pub(crate) fn composing_summary(self) -> Option<String> {
        let inner = self.inner();
        inner.epoch.get();
        inner.store.with(|store| {
            let t = store.timeline.as_ref()?;
            let parts: Vec<&str> = [
                t.composing.agent.as_deref(),
                t.composing.model.as_deref(),
                t.composing.reasoning.as_deref(),
            ]
            .into_iter()
            .flatten()
            .collect();
            (!parts.is_empty()).then(|| parts.join(" · "))
        })
    }
    pub(crate) fn load_timeline(self, timeline: SessionTimeline) {
        let inner = self.inner();
        batch(|| {
            inner.has_timeline.set(true);
            inner.has_bot_chat.set(timeline.bot_chat.is_some());
            inner.row_count.set(row_count_for(&timeline));
            inner.chat_count.set(chat_count_for(&timeline));
            inner.turn_state.set(timeline.state.clone());
            inner.writer.set(timeline.composing.writer);
            inner.store.with(|s| {
                s.first = 0;
                s.chat_first = 0;
                s.timeline = Some(timeline.clone());
            });
            inner.first.set(0);
            inner.chat_first.set(0);
            self.timeline.set(Some(timeline));
            inner.epoch.update(|n| *n = n.wrapping_add(1));
        });
    }
    pub(crate) async fn attach(self) {
        let inner = self.inner();
        let (m, id) = inner.target.get();
        if let Err(e) = inner.client.get().attach(&m, &id).await {
            self.failed(e);
        }
    }
    pub(crate) fn reconnect(self) {
        self.inner().detached.set(false);
        self.error.set(String::new());
        spawn(async move {
            self.attach().await;
        });
    }
    pub(crate) async fn close(self) {
        let inner = self.inner();
        let (m, id) = inner.target.get();
        inner.client.get().end_follow(&m, &id).await;
        batch(|| {
            self.settings.set(None);
            self.messaging.set(Messaging::Unknown);
            self.timeline.set(None);
            inner.store.with(|s| {
                s.timeline = None;
                s.first = 0;
                s.chat_first = 0;
            });
            inner.has_timeline.set(false);
            inner.row_count.set(0);
            inner.chat_count.set(0);
            inner.has_bot_chat.set(false);
            inner.turn_state.set(TurnState::Idle);
            inner.writer.set(SessionWriter::Person);
            self.inputs.set(Vec::new());
            self.error.set(String::new());
            inner.detached.set(false);
            self.busy.set(false);
            self.details.set(false);
            inner.retry.set(None);
            self.surfaces.update(HashMap::clear);
            self.arrivals.update(|a| {
                a.away = false;
                a.pending.clear();
            });
            inner.first.set(0);
            inner.chat_first.set(0);
            inner.epoch.update(|n| *n = n.wrapping_add(1));
        });
    }
    pub(crate) fn earlier(self) {
        let inner = self.inner();
        if inner.detached.get() {
            return;
        }
        let Some(key) = inner.store.with(|s| s.timeline.as_ref()?.earlier) else {
            return;
        };
        spawn(async move {
            let (m, id) = inner.target.get();
            if let Err(e) = inner.client.get().load_earlier(&m, &id, key).await
                && e != ClientError::HistoryMoved
            {
                self.failed(e);
            }
        });
    }
    pub(crate) async fn answer(self, input: u64, reply: InputReply) -> Result<(), ClientError> {
        let inner = self.inner();
        let (m, id) = inner.target.get();
        if inner.detached.get() {
            return Err(ClientError::NotAttached { session: id });
        }
        inner.client.get().answer(&m, &id, input, reply).await
    }
    pub(crate) fn refresh_settings(self) {
        let inner = self.inner();
        let client = inner.client.get();
        let next = inner.target.with(|(m, id)| {
            // A reconnect is not a change of session. Keep its draft or channel label.
            let messaging = client.messaging(m, id);
            let missing_name = messaging == Messaging::Channel(None)
                && matches!(self.messaging.get_untracked(), Messaging::Channel(Some(_)));
            if messaging != Messaging::Unknown && !missing_name {
                self.messaging.set(messaging);
            }
            client.session_settings(m, id)
        });
        if self.settings.with(|shown| *shown != next) {
            self.settings.set(next);
        }
    }
    pub(crate) fn choose(
        self,
        setting: rho_mobile_core::Setting,
    ) -> Option<rho_mobile_core::ModelPick> {
        let inner = self.inner();
        let (m, id) = inner.target.get();
        match inner.client.get().change_setting(&m, &id, setting) {
            Ok(ask) => ask,
            Err(e) => {
                self.failed(e);
                self.refresh_settings();
                None
            }
        }
    }
    pub(crate) fn writable(self) -> bool {
        let inner = self.inner();
        self.messaging.get() == Messaging::Direct
            && !inner.detached.get()
            && inner.has_timeline.get()
            && !matches!(inner.turn_state.get(), TurnState::NotRestored { .. })
            && matches!(
                inner.writer.get(),
                SessionWriter::Person | SessionWriter::Ended { continuable: true }
            )
    }
    pub(crate) fn running(self) -> bool {
        matches!(
            self.inner().turn_state.get(),
            TurnState::Running { .. } | TurnState::NeedsYou { .. }
        )
    }
    fn failed(self, error: ClientError) {
        self.error.set(match error {
            ClientError::NotConnected { .. } | ClientError::Closed => "Disconnected".into(),
            ClientError::NotAttached { .. } => "Session unavailable".into(),
            other => other.to_string(),
        });
    }
    pub(crate) fn submit(self) {
        if self.busy.get() || !self.writable() {
            return;
        }
        let inner = self.inner();
        let (m, id) = inner.target.get();
        let client = inner.client.get();
        let text = self.draft.get();
        let stop = text.trim().is_empty();
        let retry = inner.retry.get().filter(|(last, _)| last == &text);
        let turn = match inner.turn_state.get_untracked() {
            TurnState::Running { turn } | TurnState::NeedsYou { turn } => Some(turn),
            _ => None,
        };
        let steer = retry.is_none() && turn.is_some();
        self.busy.set(true);
        self.error.set(String::new());
        spawn(async move {
            let result = if stop {
                client.stop(&m, &id, turn).await
            } else if steer {
                client.steer(&m, &id, &text, vec![]).await
            } else {
                let (_, key) = retry.unwrap_or_else(|| (text.clone(), PromptKey::new()));
                inner.retry.set(Some((text.clone(), key.clone())));
                client.prompt(&m, &id, &text, vec![], &key).await
            };
            self.busy.set(false);
            match result {
                Err(error) => self.failed(error),
                Ok(()) if !stop => {
                    inner.retry.set(None);
                    if self.draft.get() == text {
                        self.draft.set(String::new());
                    }
                }
                Ok(()) => (),
            }
        });
    }
    pub(crate) fn apply(self, event: ClientEvent) {
        use ClientEvent::*;
        let inner = self.inner();
        if matches!(
            event,
            TimelineReplaced { .. } | ComposingChanged { .. } | TurnChanged { .. }
        ) {
            self.refresh_settings();
        }
        batch(|| match event {
            TimelineReplaced { timeline, .. } => {
                inner.detached.set(false);
                self.error.set(String::new());
                self.arrivals.update(|a| a.pending.clear());
                // The daemon can reuse input IDs after a restart.
                self.replay.update(|n| *n += 1);
                self.inputs.set(timeline.inputs.clone());
                self.load_timeline(timeline);
            }
            SessionDetached { reason, .. } => {
                self.settings.set(None);
                inner.detached.set(true);
                self.inputs.set(Vec::new());
                self.error.set(match reason {
                    DetachReason::Deleted => "Session deleted".into(),
                    DetachReason::Failed { message } => message,
                });
            }
            SurfaceChanged { surface, .. } => self.surfaces.update(|calls| {
                if let Some(call) = surface.call {
                    calls.insert(surface.id, call);
                } else {
                    calls.remove(&surface.id);
                }
            }),
            InputAsked { input, .. } => self.inputs.update(|inputs| inputs.push(input)),
            InputResolved { input, .. } => self
                .inputs
                .update(|inputs| inputs.retain(|i| i.id != input)),
            TimelineChanged { change, .. } => {
                let mut row_notify: Option<std::ops::Range<i64>> = None;
                let mut chat_notify: Vec<i64> = Vec::new();
                let mut next_row_count = None;
                let mut next_chat_count = None;
                let mut next_has_bot_chat = None;
                inner.store.with(|store| {
                    let Some(t) = store.timeline.as_mut() else {
                        return;
                    };
                    self.arrivals.update(|a| a.changed(t, &change));
                    let old_len = t.rows.len();
                    let mut changed_from = change.rows_from as usize;
                    for turn in t
                        .turns
                        .iter()
                        .skip(change.turns_from as usize)
                        .chain(change.turns.iter())
                    {
                        changed_from = changed_from.min(turn.rows.start as usize);
                    }
                    t.rows.truncate(change.rows_from as usize);
                    t.rows.extend(change.rows);
                    t.turns.truncate(change.turns_from as usize);
                    t.turns.extend(change.turns);
                    let new_len = t.rows.len();
                    let end = old_len.max(new_len) + usize::from(has_turn_footer(&t.state));
                    if changed_from < end {
                        row_notify =
                            Some((store.first + changed_from as i64)..(store.first + end as i64));
                    }

                    let old_chat = t.bot_chat.take();
                    t.bot_chat = change.bot_chat;
                    let old_chat_len = old_chat.as_ref().map_or(0, |c| c.rows.len());
                    let new_chat_len = t.bot_chat.as_ref().map_or(0, |c| c.rows.len());
                    let max_chat = old_chat_len.max(new_chat_len);
                    for i in 0..max_chat {
                        let old_r = old_chat.as_ref().and_then(|c| c.rows.get(i));
                        let new_r = t.bot_chat.as_ref().and_then(|c| c.rows.get(i));
                        if old_r != new_r {
                            chat_notify.push(store.chat_first + i as i64);
                        }
                    }
                    let old_footer = old_chat.as_ref().and_then(|c| chat_footer_state(t, c));
                    let new_footer = t.bot_chat.as_ref().and_then(|c| chat_footer_state(t, c));
                    if old_footer != new_footer || old_chat_len != new_chat_len {
                        chat_notify.push(store.chat_first + old_chat_len as i64);
                        chat_notify.push(store.chat_first + new_chat_len as i64);
                    }
                    next_has_bot_chat = Some(t.bot_chat.is_some());
                    next_row_count = Some(row_count_for(t));
                    next_chat_count = Some(chat_count_for(t));
                });
                let mut chat_mode_changed = false;
                if let Some(v) = next_has_bot_chat {
                    chat_mode_changed = inner.has_bot_chat.get_untracked() != v;
                    inner.has_bot_chat.set(v);
                }
                if let Some(c) = next_row_count {
                    inner.row_count.set(c);
                }
                if let Some(c) = next_chat_count {
                    inner.chat_count.set(c);
                }
                if chat_mode_changed {
                    inner.epoch.update(|n| *n = n.wrapping_add(1));
                }
                if let Some(range) = row_notify {
                    inner.watchers.with(|w| w.notify_range(false, range));
                }
                if !chat_notify.is_empty() {
                    inner.watchers.with(|w| {
                        for key in chat_notify {
                            w.notify_key(true, key);
                        }
                    });
                }
            }
            TimelinePrepended { page, .. } => {
                let mut applied = None;
                inner.store.with(|store| {
                    let Some(t) = store.timeline.as_mut() else {
                        return;
                    };
                    if t.earlier != Some(page.key) {
                        return;
                    }
                    let shift = page.rows.len() as i64 - i64::from(page.replaces);
                    let prepended_rows = page.rows.len() as i64;
                    let chat_shift = match (&t.bot_chat, &page.bot_chat) {
                        (Some(old), Some(new)) => new.rows.len() as i64 - old.rows.len() as i64,
                        _ => 0,
                    };
                    let page_for_timeline = page.clone();
                    prepend(t, page);
                    store.first -= shift;
                    store.chat_first -= chat_shift;
                    applied = Some((
                        store.first,
                        store.chat_first,
                        prepended_rows,
                        chat_shift,
                        row_count_for(t),
                        chat_count_for(t),
                        t.bot_chat.is_some(),
                        t.state.clone(),
                        page_for_timeline,
                    ));
                });
                if let Some((
                    new_first,
                    new_chat_first,
                    prepended_rows,
                    chat_shift,
                    r_count,
                    c_count,
                    has_chat,
                    state,
                    page_for_timeline,
                )) = applied
                {
                    let chat_mode_changed = inner.has_bot_chat.get_untracked() != has_chat;
                    inner.first.set(new_first);
                    inner.chat_first.set(new_chat_first);
                    inner.has_bot_chat.set(has_chat);
                    inner.row_count.set(r_count);
                    inner.chat_count.set(c_count);
                    inner.turn_state.set(state);
                    if chat_mode_changed {
                        inner.epoch.update(|n| *n = n.wrapping_add(1));
                    }
                    self.timeline.update(|t| {
                        if let Some(t) = t {
                            prepend(t, page_for_timeline);
                        }
                    });
                    // Existing rows below the join keep their stable keys and stay untouched.
                    inner
                        .watchers
                        .with(|w| w.notify_range(false, new_first..(new_first + prepended_rows)));
                    if chat_shift > 0 {
                        inner.watchers.with(|w| {
                            w.notify_range(true, new_chat_first..(new_chat_first + chat_shift + 1))
                        });
                    }
                }
            }
            TurnChanged { state, .. } => {
                let mut footer_keys = None;
                let mut counts = None;
                inner.store.with(|store| {
                    let Some(t) = store.timeline.as_mut() else {
                        return;
                    };
                    let row_footer_key = store.first + t.rows.len() as i64;
                    let chat_footer_key = t
                        .bot_chat
                        .as_ref()
                        .map(|c| store.chat_first + c.rows.len() as i64);
                    t.state = state.clone();
                    footer_keys = Some((row_footer_key, chat_footer_key));
                    counts = Some((row_count_for(t), chat_count_for(t)));
                });
                inner.turn_state.set(state.clone());
                self.timeline.update(|t| {
                    if let Some(t) = t {
                        t.state = state;
                    }
                });
                if let Some((r_count, c_count)) = counts {
                    inner.row_count.set(r_count);
                    inner.chat_count.set(c_count);
                }
                if let Some((row_footer_key, chat_footer_key)) = footer_keys {
                    inner.watchers.with(|w| {
                        w.notify_key(false, row_footer_key);
                        if let Some(k) = chat_footer_key {
                            w.notify_key(true, k);
                        }
                    });
                }
            }
            ComposingChanged { composing, .. } => {
                inner.writer.set(composing.writer);
                inner.store.with(|store| {
                    if let Some(t) = store.timeline.as_mut() {
                        t.composing = composing.clone();
                    }
                });
                self.timeline.update(|t| {
                    if let Some(t) = t {
                        t.composing = composing;
                    }
                });
            }
            _ => (),
        });
    }
}

fn prepend(t: &mut SessionTimeline, page: TimelinePage) {
    let shift = page.rows.len() as u32 - page.replaces;
    t.rows.splice(..page.replaces as usize, page.rows);
    for turn in &mut t.turns {
        for span in std::iter::once(&mut turn.rows).chain(&mut turn.working) {
            span.start += shift;
            span.end += shift;
        }
        for pin in &mut turn.pinned {
            *pin += shift;
        }
    }
    t.turns.splice(..0, page.turns);
    t.state = page.state;
    t.earlier = page.earlier;
    t.bot_chat = page.bot_chat;
}

#[cfg(test)]
mod tests {
    use super::*;
    use nsh_engine::{EngineConfig, Root};
    use nsh_testing::Headless;
    use rho_mobile_core::FakeMachine;

    #[component]
    fn ReusedRequest() -> impl IntoElement {
        let open = Open::new(
            signal_with(Arc::new(Client::new()), SignalEquals::Never),
            "desk".into(),
            "work".into(),
        );
        let replace = move |title: &'static str| {
            open.apply(ClientEvent::TimelineReplaced {
                machine: "desk".into(),
                session: "work".into(),
                resume: rho_mobile_core::Resume::Reset,
                timeline: SessionTimeline {
                    rows: vec![],
                    turns: vec![],
                    state: TurnState::Idle,
                    earlier: None,
                    bot_chat: None,
                    composing: rho_mobile_core::Composing {
                        queued: None,
                        writer: SessionWriter::Person,
                        agent: None,
                        model: None,
                        reasoning: None,
                        context: None,
                    },
                    inputs: vec![InputPrompt {
                        id: 1,
                        title: title.into(),
                        description: None,
                        for_person: true,
                        form: rho_mobile_core::InputForm::Choices {
                            choices: vec![rho_mobile_core::InputOption {
                                id: "once".into(),
                                label: "Allow once".into(),
                                kind: rho_mobile_core::OptionKind::Accept,
                            }],
                            text: None,
                            plan: false,
                        },
                    }],
                },
            })
        };
        spawn(async move { replace("First command") });
        view()
            .flex_1()
            .child(crate::cards::cards(open))
            .child(
                nsh_base::button()
                    .test_id("replay")
                    .on_press(move || {
                        spawn(async move { replace("Second command") });
                    })
                    .child(text("Replay")),
            )
            .child(text(move || format!("Replay {}", open.replay.get())))
    }

    #[test]
    fn replay_with_reused_input_id_shows_the_new_command() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<ReusedRequest>())).unwrap();
        app.wait_for("text:First command")?;
        app.press("id:replay")?;
        app.wait_for("text:Replay 2")?;
        app.wait_for("text:Second command")?;
        assert!(!app.screen().matches("text:First command")?);
        Ok(())
    }

    #[component]
    fn Recovery() -> impl IntoElement {
        let client = Arc::new(Client::new());
        let open = Open::new(
            signal_with(client.clone(), SignalEquals::Never),
            "desk".into(),
            "old".into(),
        );
        let done = signal(false);
        spawn(async move {
            let machine = FakeMachine::start_history();
            client.connect(&machine.machine("desk".into())).unwrap();
            loop {
                match client.next_event().await {
                    ClientEvent::SessionListState {
                        state: rho_mobile_core::ListState::Current,
                        ..
                    } => open.attach().await,
                    replay @ ClientEvent::TimelineReplaced { .. } => {
                        open.apply(replay.clone());
                        let before = open.timeline.get().unwrap();
                        assert!(open.writable());
                        open.apply(ClientEvent::SessionDetached {
                            machine: "desk".into(),
                            session: "old".into(),
                            reason: DetachReason::Failed {
                                message: "Unavailable".into(),
                            },
                        });
                        assert_eq!(open.timeline.get().unwrap(), before);
                        assert_eq!(open.error.get(), "Unavailable");
                        assert!(!open.writable());
                        assert!(matches!(
                            open.answer(1, InputReply::Decline).await,
                            Err(ClientError::NotAttached { .. })
                        ));
                        open.apply(replay);
                        assert!(open.error.get().is_empty());
                        assert!(open.writable());
                        done.set(true);
                        break;
                    }
                    _ => (),
                }
            }
        });
        text(move || if done.get() { "Recovered" } else { "Opening" })
    }

    #[test]
    fn detach_keeps_history_read_only_until_reattached() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<Recovery>())).unwrap();
        app.wait_for("text:Recovered")
    }

    #[component]
    fn CloseAndStreaming() -> impl IntoElement {
        let client = Arc::new(Client::new());
        let pump = client.clone();
        spawn(async move {
            loop {
                let _ = pump.next_event().await;
            }
        });
        let open = Open::new(
            signal_with(client, SignalEquals::Never),
            "desk".into(),
            "atlas".into(),
        );
        let done = signal(false);
        spawn(async move {
            open.load_timeline(SessionTimeline {
                rows: vec![
                    TimelineRow::User {
                        entry: 0,
                        text: "First".into(),
                        images: vec![],
                        origin: None,
                    },
                    TimelineRow::Agent {
                        entry: 1,
                        text: "Chunk 1".into(),
                    },
                ],
                bot_chat: None,
                turns: vec![],
                state: TurnState::Running {
                    turn: rho_mobile_core::RunningTurn {
                        key: None,
                        index: None,
                        since: std::time::SystemTime::UNIX_EPOCH,
                        delay: None,
                    },
                },
                earlier: None,
                inputs: vec![],
                composing: rho_mobile_core::Composing {
                    queued: None,
                    writer: SessionWriter::Person,
                    agent: None,
                    model: None,
                    reasoning: None,
                    context: None,
                },
            });
            let row0_rev = signal(0_u64);
            let row1_rev = signal(0_u64);
            open.watch_row(false, 0, row0_rev);
            open.watch_row(false, 1, row1_rev);
            open.apply(ClientEvent::TimelineChanged {
                machine: "desk".into(),
                session: "atlas".into(),
                change: rho_mobile_core::TimelineChange {
                    rows_from: 1,
                    rows: vec![TimelineRow::Agent {
                        entry: 1,
                        text: "Chunk 1 + Chunk 2".into(),
                    }],
                    turns_from: 0,
                    turns: vec![],
                    truncated_entry: None,
                    bot_chat: None,
                },
            });
            assert_eq!(row0_rev.get_untracked(), 0);
            assert_eq!(row1_rev.get_untracked(), 1);
            assert!(open.is_streaming_key(1, false));
            assert!(!open.is_streaming_key(0, false));

            open.busy.set(true);
            open.details.set(true);
            open.apply(ClientEvent::SessionDetached {
                machine: "desk".into(),
                session: "atlas".into(),
                reason: DetachReason::Failed {
                    message: "Lost".into(),
                },
            });
            assert!(open.is_detached());
            assert_eq!(open.error.get_untracked(), "Lost");

            open.close().await;
            assert!(!open.is_detached());
            assert!(open.error.get_untracked().is_empty());
            assert!(!open.busy.get_untracked());
            assert!(!open.details.get_untracked());
            assert_eq!(open.count(false), 0);
            done.set(true);
        });
        text(move || if done.get() { "Verified" } else { "Running" })
    }

    #[test]
    fn close_resets_state_and_streaming_notifies_changed_rows_only() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<CloseAndStreaming>())).unwrap();
        app.wait_for("text:Verified")
    }
}
