//! The client replays recordings on the build host. Phones only need the
//! resulting timeline and a local echo for trying out the composer.
use nsh_core::prelude::*;
use rho_mobile_core::{ClientError, InputPrompt, InputReply};
use rho_mobile_core::{RowSpan, SessionTimeline, TimelineRow, Turn, TurnState, UniFfiTag};

include!(concat!(env!("OUT_DIR"), "/recordings.rs"));

#[derive(Clone, Copy, PartialEq)]
pub struct Open {
    pub timeline: Signal<Option<SessionTimeline>>,
    pub draft: Signal<String>,
    pub inputs: Signal<Vec<InputPrompt>>,
    target: Signal<(String, String)>,
}

pub(crate) fn open(recording: &'static str) -> Open {
    Open {
        timeline: signal(Some(load(recording).1)),
        draft: signal(String::new()),
        inputs: signal(Vec::new()),
        target: signal(Default::default()),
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
    pub(crate) async fn answer(self, input: u64, reply: InputReply) -> Result<(), ClientError> {
        let (machine, session) = self.target.get();
        use_context::<crate::live::Live>()
            .unwrap()
            .client
            .get()
            .answer(&machine, &session, input, reply)
            .await
    }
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replay_in_a_phone_container() {
        // CI runs the test binary with an iPhone-length TMPDIR.
        #[cfg(unix)]
        if std::env::var_os("RHO_PHONE_CONTAINER").is_some() {
            let path = std::env::temp_dir().join("run/daemon.sock");
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            assert!(path.as_os_str().len() > 103);
            assert!(std::os::unix::net::UnixListener::bind(path).is_err());
        }
        let (title, timeline) = load("recorded-session.jsonl");
        assert!(title.contains("tally"));
        assert_eq!(timeline.composing.model.as_deref(), Some("Claude Opus 5.5"));
        assert!(
            timeline
                .rows
                .iter()
                .any(|r| matches!(r, TimelineRow::Work(_)))
        );
        assert!(matches!(
            timeline.rows.last(),
            Some(TimelineRow::Agent { .. })
        ));
    }

    #[test]
    fn steer_extends_a_turn_and_a_stopped_turn_cannot_reply_to_the_next_prompt() {
        let (_, mut timeline) = load("recorded-session.jsonl");
        let first = send(&mut timeline, "first".into()).unwrap();
        assert!(send(&mut timeline, "steer".into()).is_none());
        assert!(
            matches!(timeline.rows.last(), Some(TimelineRow::User {text, ..}) if text == "steer")
        );
        timeline.state = TurnState::Cancelled;
        let second = send(&mut timeline, "second".into()).unwrap();
        assert_eq!(second, first + 1);
        reply(&mut timeline, first);
        assert!(matches!(timeline.state, TurnState::Running { .. }));
        reply(&mut timeline, second);
        assert_eq!(timeline.state, TurnState::Idle);
        assert!(matches!(
            timeline.rows.last(),
            Some(TimelineRow::Agent { .. })
        ));
    }
}
