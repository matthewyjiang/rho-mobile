//! rho's phone app on Native Shell: a spike of the transcript screen, on
//! `rho-mobile-core`, drawn with rho-ui's colors and spacing.

mod composer;
mod design;
mod session;
mod transcript;

use design::{Icon, SIBLING, icon, ink, quiet};
use nsh_core::element::desktop::window as app_window;
use nsh_core::prelude::*;

/// The app's UI set (`nsh.json` `"rust"`).
#[native_module("app-nsh/native")]
fn native(registry: &mut Registry) {
    registry.register::<App>();
    registry.assets(assets!());
}

/// The application's root: one session's transcript over its composer.
#[component]
pub fn App() -> impl IntoElement {
    let short = session::open();
    let long = session::open_recording("long-session.jsonl");
    let drafts = [signal(String::new()), signal(String::new())];
    let selected = signal(false);
    app_window().id("main").content(move || {
        dynamic(move || {
            let is_long = selected.get();
            let open = if is_long { long } else { short };
            let list = element_ref();
            view()
                .flex_1()
                .bg(move || nsh_base::theme().background)
                .pt_safe_area()
                .pb_keyboard()
                .child(header(open, selected))
                .child(transcript::transcript(open.timeline, list))
                .child(composer::composer(open, drafts[usize::from(is_long)], list))
        })
    })
}

fn header(open: session::Open, selected: Signal<bool>) -> impl IntoElement {
    view()
        .flex_row()
        .items_center()
        .h(px(44.0))
        .px_4()
        .gap(SIBLING)
        .bg(design::chrome)
        .border_b_1()
        .border_color(move || nsh_base::theme().border)
        .child(
            nsh_base::button()
                .test_id("switch-session")
                .size(px(44.0))
                .items_center()
                .justify_center()
                .accessibility_label("Switch session")
                .on_press(move || selected.set(open.recording == "recorded-session.jsonl"))
                .child(icon(Icon::Panel, 18.0, quiet)),
        )
        .child(text("tally").text_size(px(14.0)).text_color(quiet))
        .child(text("/").text_size(px(14.0)).text_color(quiet))
        .child(
            text(open.title)
                .flex_1()
                .number_of_lines(1)
                .text_size(px(14.0))
                .text_color(ink),
        )
}
#[cfg(test)]
mod tests {
    use super::*;
    use nsh_engine::{EngineConfig, Root};
    use nsh_testing::Headless;

    #[test]
    fn send_two_lines_above_the_keyboard() -> Result<(), String> {
        let mut config = EngineConfig::new(Root::of::<App>());
        config.environment.keyboard_height = px(336.0);
        let mut app = Headless::start(config).unwrap();
        let bounds = |app: &Headless, id| app.screen().layout(id).unwrap().unwrap().bounds;
        let list = bounds(&app, "id:transcript");
        app.type_text("id:composer", "Try again")?;
        let line = bounds(&app, "id:composer");
        assert!(bounds(&app, "id:transcript").size.height <= list.size.height - px(336.0));
        app.type_text("id:composer", "\nwith ties")?;
        assert!(bounds(&app, "id:composer").size.height > line.size.height);
        assert_eq!(
            app.screen().input_text("id:composer")?,
            Some("Try again\nwith ties")
        );
        app.press("id:send")?;
        assert_eq!(app.screen().input_text("id:composer")?, Some(""));
        app.wait_for("id:transcript >> text:/Try again/")?;
        app.wait_for("Steer")
    }

    #[test]
    fn send_from_earlier_in_the_long_recording() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.press("id:switch-session")?;
        app.wait_for("text:/Batch 1:/")?;
        app.scroll("id:transcript", px(12000.0))?;
        app.type_text("id:composer", "Check once more")?;
        app.press("id:send")?;
        app.wait_for("id:transcript >> text:Check once more")?;
        app.wait_for("text:/120,000 rows/")
    }
}
