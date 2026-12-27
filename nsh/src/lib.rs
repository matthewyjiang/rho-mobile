//! rho's phone app on Native Shell: a spike of the transcript screen, on
//! `rho-mobile-core`, drawn with rho-ui's colors and spacing.

mod composer;
mod design;
#[cfg(target_os = "ios")]
mod phone;
mod session;
mod transcript;

use design::{BODY, Icon, SIBLING, SMALL, icon, ink, quiet};
use nsh_base::{SheetEvent, button, sheet, theme};
use nsh_core::element::desktop::window as app_window;
use nsh_core::prelude::*;

/// The app's UI set (`nsh.json` `"rust"`).
#[native_module("app-nsh/native")]
fn native(registry: &mut Registry) {
    #[cfg(target_os = "ios")]
    phone::observe();
    registry.register::<App>();
    registry.assets(assets!());
}

/// The application's root: one session's transcript over its composer.
#[component]
pub fn App() -> impl IntoElement {
    let sessions = Owner::current();
    let short = session::open();
    let long = session::open_recording("long-session.jsonl");
    let drafts = [signal(String::new()), signal(String::new())];
    let selected = signal(false);
    #[cfg(target_os = "ios")]
    let checking = signal(false);
    app_window().id("main").content(move || {
        dynamic(move || {
            #[cfg(target_os = "ios")]
            if checking.get() {
                return view()
                    .flex_1()
                    .bg(move || theme().background)
                    .pt_safe_area()
                    .pb(move || safe_area().bottom)
                    .child(phone::screen(checking));
            }
            let is_long = selected.get();
            let open = if is_long { long } else { short };
            let list = element_ref();
            view()
                .flex_1()
                .bg(move || nsh_base::theme().background)
                .pt_safe_area()
                .pb_keyboard()
                .child(header(
                    open,
                    [short, long],
                    selected,
                    #[cfg(target_os = "ios")]
                    checking,
                ))
                .child(transcript::transcript(open.timeline, list))
                .child(composer::composer(
                    open,
                    drafts[usize::from(is_long)],
                    list,
                    sessions,
                ))
        })
    })
}

fn header(
    open: session::Open,
    recordings: [session::Open; 2],
    selected: Signal<bool>,
    #[cfg(target_os = "ios")] checking: Signal<bool>,
) -> impl IntoElement {
    let showing = signal(false);
    let model = move || {
        open.timeline.with(|t| {
            let Some(t) = t else { return String::new() };
            [
                t.composing.model.as_deref(),
                t.composing.reasoning.as_deref(),
            ]
            .into_iter()
            .flatten()
            .collect::<Vec<_>>()
            .join(" · ")
        })
    };
    let rows = view().children(recordings.into_iter().map(move |target| {
        let current = target.recording == open.recording;
        button()
            .min_h(px(56.0))
            .justify_center()
            .selected(current)
            .on_press(move || {
                showing.set(false);
                selected.set(target.recording == recordings[1].recording);
            })
            .child(
                text(target.title)
                    .text_size(BODY)
                    .text_color(move || if current { theme().primary } else { ink() }),
            )
    }));
    #[cfg(target_os = "ios")]
    let rows = rows.child(
        button()
            .min_h(px(56.0))
            .justify_center()
            .on_press(move || {
                showing.set(false);
                checking.set(true);
            })
            .child(text(phone::TITLE).text_size(BODY).text_color(ink)),
    );
    view()
        .bg(design::chrome)
        .border_b_1()
        .border_color(move || theme().border)
        .child(
            button()
                .test_id("switch-session")
                .accessibility_label(format!("{}, switch session", open.title))
                .on_press(move || {
                    dismiss_keyboard();
                    showing.set(true)
                })
                .active(|s| s.opacity(0.7))
                .min_h(px(56.0))
                .py(SIBLING)
                .px_4()
                .flex_row()
                .gap(px(12.0))
                .items_center()
                .child(icon(Icon::Sessions, 22.0, || theme().primary))
                .child(
                    view()
                        .flex_1()
                        .child(
                            text(open.title)
                                .text_size(BODY)
                                .text_color(ink)
                                .font_weight(FontWeight::SEMIBOLD)
                                .number_of_lines(1),
                        )
                        .child(
                            text(model)
                                .text_size(SMALL)
                                .text_color(quiet)
                                .number_of_lines(1),
                        ),
                )
                .child(icon(Icon::Open, 20.0, ink)),
        )
        .child(panel(showing, "Sessions", rows))
}

fn panel(
    showing: Signal<bool>,
    title: &'static str,
    content: impl IntoElement,
) -> impl IntoElement {
    sheet()
        .open(move || Some(showing.get()))
        .close_on_swipe(true)
        .accessibility_label(title)
        .backdrop_style(|s| s.bg(theme().foreground.opacity(0.32)))
        .on_open_change(move |e: &SheetEvent| {
            if let SheetEvent::OpenChange(next, _) = e {
                showing.set(*next);
            }
        })
        .child(
            view()
                .rounded_t(px(20.0))
                .bg(move || theme().card)
                .px_4()
                .pt(SIBLING)
                .pb(move || safe_area().bottom + SIBLING)
                .child(
                    view().items_center().child(
                        view()
                            .w(px(48.0))
                            .h(px(4.0))
                            .rounded(px(2.0))
                            .bg(move || theme().input),
                    ),
                )
                .child(
                    view()
                        .flex_row()
                        .items_center()
                        .border_b_1()
                        .border_color(move || theme().border)
                        .child(
                            text(title)
                                .text_size(BODY)
                                .font_weight(FontWeight::SEMIBOLD)
                                .text_color(ink)
                                .flex_1(),
                        )
                        .child(
                            button()
                                .min_w(px(48.0))
                                .min_h(px(48.0))
                                .justify_center()
                                .on_press(move || showing.set(false))
                                .child(
                                    text("Done")
                                        .text_size(BODY)
                                        .text_color(move || theme().primary),
                                ),
                        ),
                )
                .child(content),
        )
}

#[cfg(test)]
mod tests {
    use super::*;
    use nsh_engine::{EngineConfig, Root};
    use nsh_testing::Headless;

    #[test]
    fn send_two_lines_above_the_keyboard() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for("id:composer")?;
        let bounds = |app: &Headless, id| app.screen().layout(id).unwrap().unwrap().bounds;
        app.type_text("id:composer", "Try again")?;
        let list = bounds(&app, "id:transcript");
        app.set_environment("keyboard opens", |e| e.keyboard_height = px(336.0))?;
        let line = bounds(&app, "id:composer");
        assert_eq!(
            bounds(&app, "id:transcript").size.height,
            list.size.height - px(336.0)
        );
        app.type_text("id:composer", "\nwith ties")?;
        assert!(bounds(&app, "id:composer").size.height > line.size.height);
        assert_eq!(
            app.screen().input_text("id:composer")?,
            Some("Try again\nwith ties")
        );
        app.press("id:send")?;
        assert_eq!(app.screen().input_text("id:composer")?, Some(""));
        app.wait_for("id:transcript >> text:/Try again/")?;
        app.wait_for("label:Stop")
    }

    #[test]
    fn double_tap_does_not_stop_a_turn() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for("id:composer")?;
        app.type_text("id:composer", "Check mixed case")?;
        app.press("id:send")?;
        app.press("id:send")?;
        app.wait_for("label:Stop")
    }

    #[test]
    fn open_and_reopen_at_the_last_reply() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for("id:composer")?;
        let last = "text:/Both sorts agree on all 120,000/";
        let open = |app: &mut Headless| -> Result<(), String> {
            app.press("id:switch-session")?;
            app.press("Compare sorting strategies")?;
            app.wait_for(last)?;
            let reply = app.screen().layout(last)?.unwrap();
            let composer = app.screen().layout("id:composer")?.unwrap();
            assert!(!reply.hidden && !reply.clipped);
            assert!(reply.bounds.bottom() <= composer.bounds.top());
            Ok(())
        };
        open(&mut app)?;
        app.scroll("id:transcript", px(-2400.0))?;
        assert!(app.screen().layout(last)?.is_none_or(|row| row.clipped));
        app.press("id:switch-session")?;
        app.press("Sort tally ties alphabetically and add test")?;
        app.wait_for("text:/one-line change/")?;
        open(&mut app)
    }

    #[test]
    fn send_from_earlier_in_the_long_recording() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for("id:composer")?;
        app.press("id:switch-session")?;
        app.wait_for("Compare sorting strategies")?;
        app.press("Compare sorting strategies")?;
        app.wait_for("text:/Both sorts agree on all 120,000/")?;
        app.scroll("id:transcript", px(-2400.0))?;
        app.type_text("id:composer", "Check once more")?;
        app.press("id:send")?;
        app.wait_for("id:transcript >> text:Check once more")?;
        app.wait_for("text:/120,000 rows/")?;
        app.press("id:switch-session")?;
        app.press("Sort tally ties alphabetically and add test")?;
        app.wait_for("text:/one-line change/")?;
        app.press("id:switch-session")?;
        app.press("Compare sorting strategies")?;
        app.wait_for("label:Compare sorting strategies, switch session")?;
        app.wait_for_within("label:Send", std::time::Duration::from_secs(10))
    }
}
