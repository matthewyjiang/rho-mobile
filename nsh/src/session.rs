//! The client replays recordings on the build host. Phones only need the
//! resulting timeline and a local echo for trying out the composer.
use nsh_core::prelude::*;
use rho_mobile_core::{RowSpan, SessionTimeline, TimelineRow, Turn, TurnState, UniFfiTag};

include!(concat!(env!("OUT_DIR"), "/recordings.rs"));

#[derive(Clone, Copy)]
pub struct Open {
    pub timeline: Signal<Option<SessionTimeline>>,
    pub recording: &'static str,
    pub title: &'static str,
}

pub(crate) fn open() -> Open {
    open_recording("recorded-session.jsonl")
}

pub(crate) fn open_recording(recording: &'static str) -> Open {
    let (title, snapshot) = load(recording);
    Open {
        recording,
        title,
        timeline: signal(Some(snapshot)),
    }
}

fn load(recording: &str) -> (&'static str, SessionTimeline) {
    let &(_, title, mut bytes) = RECORDINGS
        .iter()
        .find(|(name, ..)| *name == recording)
        .expect("a bundled recording");
    let timeline = <SessionTimeline as uniffi::FfiConverter<UniFfiTag>>::try_read(&mut bytes)
        .expect("the build host encoded this timeline");
    (title, timeline)
}

impl Open {
    pub(crate) fn running(self) -> bool {
        self.timeline.with(|timeline| {
            timeline.as_ref().is_some_and(|timeline| {
                matches!(
                    timeline.state,
                    TurnState::Running { .. } | TurnState::NeedsYou { .. }
                )
            })
        })
    }

    pub(crate) fn send(self, text: String) {
        self.timeline.update(|shown| {
            let Some(timeline) = shown else { return };
            if let Some(index) = send(timeline, text) {
                set_timeout(std::time::Duration::from_secs(6), move || {
                    self.timeline.update(|shown| {
                        if let Some(timeline) = shown {
                            reply(timeline, index);
                        }
                    });
                });
            }
        });
    }

    pub(crate) fn stop(self) {
        if self.running() {
            self.timeline.update(|shown| {
                if let Some(timeline) = shown {
                    timeline.state = TurnState::Cancelled;
                }
            });
        }
    }
}

// Milestone 1 stands in for the daemon after the recording ends. Steers
// extend the current turn; only its first prompt schedules a reply.
fn send(timeline: &mut SessionTimeline, text: String) -> Option<u32> {
    let start = u32::try_from(timeline.rows.len()).unwrap();
    timeline.rows.push(TimelineRow::User {
        entry: u32::MAX - start,
        text,
        images: Vec::new(),
        origin: None,
    });
    if matches!(timeline.state, TurnState::Running { .. }) {
        timeline.turns.last_mut().unwrap().rows.end += 1;
        return None;
    }
    let index = u32::try_from(timeline.turns.len()).unwrap();
    timeline.turns.push(Turn {
        rows: RowSpan {
            start,
            end: start + 1,
        },
        working: None,
        pinned: Vec::new(),
        took: None,
    });
    timeline.state = TurnState::Running {
        turn: rho_mobile_core::RunningTurn {
            index: Some(index),
            since: std::time::SystemTime::now(),
            delay: None,
        },
    };
    Some(index)
}

fn reply(timeline: &mut SessionTimeline, index: u32) {
    let TurnState::Running { turn } = &timeline.state else {
        return;
    };
    if turn.index != Some(index) {
        return;
    }
    let last = timeline.turns.last_mut().unwrap();
    timeline.rows.push(TimelineRow::Agent {
        entry: u32::MAX - last.rows.end,
        text: "Got it.".to_owned(),
    });
    last.rows.end += 1;
    last.took = turn.since.elapsed().ok();
    timeline.state = TurnState::Idle;
}
