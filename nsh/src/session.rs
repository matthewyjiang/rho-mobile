use nsh_core::prelude::*;
use rho_mobile_core::{
    Client, ClientError, ClientEvent, DetachReason, InputPrompt, InputReply, PromptKey,
    SessionTimeline, SessionWriter, TimelinePage, TimelineRow, TurnState,
};
use std::sync::Arc;

#[derive(Clone, Copy, PartialEq)]
pub struct Open {
    pub timeline: Signal<Option<SessionTimeline>>,
    pub draft: Signal<String>,
    pub inputs: Signal<Vec<InputPrompt>>,
    pub error: Signal<String>,
    pub busy: Signal<bool>,
    client: Signal<Arc<Client>>,
    target: Signal<(String, String)>,
    retry: Signal<Option<(String, PromptKey)>>,
}

impl Open {
    pub fn new(client: Signal<Arc<Client>>, machine: String, id: String) -> Self {
        Self {
            client,
            target: signal((machine, id)),
            timeline: signal(None),
            draft: signal(String::new()),
            inputs: signal(Vec::new()),
            error: signal(String::new()),
            busy: signal(false),
            retry: signal(None),
        }
    }
    pub(crate) fn matches(self, machine: &str, id: &str) -> bool {
        self.target.with(|(m, i)| m == machine && i == id)
    }
    pub(crate) async fn attach(self) {
        let (m, id) = self.target.get();
        if let Err(e) = self.client.get().attach(&m, &id).await {
            self.failed(e);
        }
    }
    pub(crate) async fn close(self) {
        let (m, id) = self.target.get();
        self.client.get().end_follow(&m, &id).await;
        self.timeline.set(None);
        self.inputs.set(Vec::new());
    }
    pub(crate) fn earlier(self) {
        let Some(key) = self.timeline.with(|t| t.as_ref()?.earlier) else {
            return;
        };
        spawn(async move {
            let (m, id) = self.target.get();
            if let Err(e) = self.client.get().load_earlier(&m, &id, key).await
                && e != ClientError::HistoryMoved
            {
                self.failed(e);
            }
        });
    }
    #[allow(dead_code, reason = "input cards land in the next change")]
    pub(crate) async fn answer(self, input: u64, reply: InputReply) -> Result<(), ClientError> {
        let (m, id) = self.target.get();
        self.client.get().answer(&m, &id, input, reply).await
    }
    pub(crate) fn writable(self) -> bool {
        self.timeline.with(|t| {
            t.as_ref().is_some_and(|t| {
                !matches!(t.state, TurnState::NotRestored { .. })
                    && matches!(
                        t.composing.writer,
                        SessionWriter::Person | SessionWriter::Ended { continuable: true }
                    )
            })
        })
    }
    pub(crate) fn running(self) -> bool {
        self.timeline.with(|t| {
            t.as_ref().is_some_and(|t| {
                matches!(
                    t.state,
                    TurnState::Running { .. } | TurnState::NeedsYou { .. }
                )
            })
        })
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
        let (m, id) = self.target.get();
        let client = self.client.get();
        let text = self.draft.get();
        let stop = text.trim().is_empty();
        let retry = self.retry.get().filter(|(last, _)| last == &text);
        let steer = retry.is_none() && self.running();
        self.busy.set(true);
        self.error.set(String::new());
        spawn(async move {
            let result = if stop {
                client.stop(&m, &id).await
            } else if steer {
                client.steer(&m, &id, &text, vec![]).await
            } else {
                let (_, key) = retry.unwrap_or_else(|| (text.clone(), PromptKey::new()));
                self.retry.set(Some((text.clone(), key.clone())));
                client.prompt(&m, &id, &text, vec![], &key).await
            };
            self.busy.set(false);
            match result {
                Err(error) => self.failed(error),
                Ok(()) if !stop => {
                    self.retry.set(None);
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
        match event {
            TimelineReplaced { timeline, .. } => {
                self.inputs.set(timeline.inputs.clone());
                self.timeline.set(Some(timeline));
            }
            SessionDetached { reason, .. } => {
                self.timeline.set(None);
                self.inputs.set(Vec::new());
                self.error.set(match reason {
                    DetachReason::Deleted => "Session deleted".into(),
                    DetachReason::Failed { message } => message,
                });
            }
            InputAsked { input, .. } => self.inputs.update(|inputs| inputs.push(input)),
            InputResolved { input, .. } => self
                .inputs
                .update(|inputs| inputs.retain(|i| i.id != input)),
            _ => self.timeline.update(|t| {
                let Some(t) = t else { return };
                match event {
                    TimelineChanged { change, .. } => {
                        t.rows.truncate(change.rows_from as usize);
                        t.rows.extend(change.rows);
                        t.turns.truncate(change.turns_from as usize);
                        t.turns.extend(change.turns);
                        t.bot_chat = change.bot_chat;
                    }
                    TimelinePrepended { page, .. } if t.earlier == Some(page.key) => {
                        prepend(t, page)
                    }
                    TurnChanged { state, .. } => t.state = state,
                    ComposingChanged { composing, .. } => t.composing = composing,
                    _ => (),
                }
            }),
        }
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

pub(crate) fn entry(row: &TimelineRow) -> u32 {
    use TimelineRow::*;
    match row {
        User { entry, .. }
        | Agent { entry, .. }
        | Notice { entry, .. }
        | Compaction { entry, .. }
        | Child { entry, .. }
        | Wake { entry, .. }
        | Surface { entry, .. } => *entry,
        Work(work) => work.entry,
        Handoff(h) => h.entry,
    }
}
