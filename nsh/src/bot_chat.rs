#[cfg(test)]
mod tests {
    use nsh_core::prelude::*;
    use nsh_engine::{EngineConfig, Root};
    use nsh_testing::Headless;
    use rho_mobile_core::{BotChat, BotChatRow, Client, Composing, SessionTimeline, SessionWriter, TimelineRow, TurnState};
    use std::sync::Arc;

    #[component]
    fn Chat() -> impl IntoElement {
        let open = crate::session::Open::new(signal_with(Arc::new(Client::new()), SignalEquals::Never), "desk".into(), "chat".into());
        open.timeline.set(Some(SessionTimeline {
            rows: vec![TimelineRow::Agent { entry: 0, text: "Check the forecast".into() }],
            bot_chat: Some(BotChat { rows: vec![BotChatRow::Post { entry: 1, text: "Clear skies".into(), mentions: String::new(), arrived: false }], activity: None }),
            turns: vec![], state: TurnState::Idle, earlier: None, inputs: vec![],
            composing: Composing { queued: None, writer: SessionWriter::Person, agent: None, model: None, reasoning: None, context: None },
        }));
        crate::transcript::transcript(open, element_ref())
    }

    #[test]
    fn notes_are_only_in_details() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<Chat>())).unwrap();
        app.wait_for("id:transcript")?;
        assert!(app.screen().layout("text:Check the forecast")?.is_none());
        app.wait_for("text:Clear skies")?;
        app.press("id:chat-details")?;
        app.wait_for("text:Check the forecast")?;
        Ok(())
    }
}
