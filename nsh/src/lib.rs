//! rho's phone home and recorded sessions on Native Shell.

mod composer;
mod design;
mod fixtures;
mod live;
mod machines;
#[cfg(target_os = "ios")]
mod phone;
mod rows;
mod search;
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

use nsh_base::{nav_page, nav_stack, toast};
use std::{collections::HashMap, time::Duration};

#[derive(Clone, Copy, PartialEq)]
enum Page {
    Session(&'static str, session::Open),
    #[cfg(target_os = "ios")]
    Settings,
}

/// Phone home, with a page for the selected session or settings.
#[component]
pub fn App() -> impl IntoElement {
    provide_context(live::Live::new());
    let owner = Owner::current();
    let sessions = stored(HashMap::new());
    let page = signal(None);
    let open = move |title: &'static str| {
        dismiss_keyboard();
        let session = owner.run(|| {
            sessions.with(|map| {
                *map.entry(title).or_insert_with(|| {
                    let recording = if title == "Ship the offline field guide" {
                        "long-session.jsonl"
                    } else {
                        "recorded-session.jsonl"
                    };
                    session::open(recording)
                })
            })
        });
        page.set(Some(Page::Session(title, session)));
    };
    app_window().id("main").content(move || {
        let notice = signal(false);
        let later = move || notice.set(true);
        #[cfg(target_os = "ios")]
        let settings = move || {
            dismiss_keyboard();
            page.set(Some(Page::Settings));
        };
        #[cfg(not(target_os = "ios"))]
        let settings = later;
        let back = move || page.set(None);
        nav_stack()
            .flex_1()
            .child(
                nav_page()
                    .header_visible(false)
                    .child(home(open, settings, later, notice)),
            )
            .child(when(
                move || page.get().is_some(),
                move || {
                    let body = view()
                        .flex_1()
                        .bg(move || theme().background)
                        .pt_safe_area();
                    let body = match page.get_untracked().unwrap() {
                        Page::Session(title, open) => {
                            let list = element_ref();
                            body.pb_keyboard()
                                .child(header(title, back, Some(open)))
                                .child(transcript::transcript(open.timeline, list))
                                .child(composer::composer(open, list, owner))
                        }
                        #[cfg(target_os = "ios")]
                        Page::Settings => body
                            .pb(move || safe_area().bottom)
                            .child(header(phone::TITLE, back, None))
                            .child(phone::screen()),
                    };
                    nav_page()
                        .header_visible(false)
                        .on_dismiss(back)
                        .child(body)
                },
            ))
    })
}

fn home(
    open: impl Fn(&'static str) + Copy + 'static,
    settings: impl Fn() + 'static,
    later: impl Fn() + Copy + 'static,
    notice: Signal<bool>,
) -> impl IntoElement {
    let query = signal(String::new());
    let filter = signal(None);
    let controls_height = signal(Points::ZERO);
    let scrolled = signal(false);
    #[cfg(target_os = "linux")]
    let picture = std::env::var("RHO_HOME_PICTURE").ok();
    #[cfg(not(target_os = "linux"))]
    let picture: Option<String> = None;
    view()
        .flex_1()
        .bg(design::chrome)
        .pt_safe_area()
        .child(
            view()
                .flex_row()
                .items_center()
                .min_h(px(52.))
                .border_b_1()
                .border_color(move || {
                    if scrolled.get() {
                        theme().border
                    } else {
                        design::chrome()
                    }
                })
                .pl_4()
                .pr(px(12.))
                .gap(SIBLING)
                .child(icon(Icon::Mark, 24., || theme().primary))
                .child(
                    text("Rho")
                        .flex_1()
                        .text_size(px(22.))
                        .font_weight(FontWeight::BOLD)
                        .text_color(ink),
                )
                .child(
                    button()
                        .accessibility_label("Settings")
                        .size(px(48.))
                        .items_center()
                        .justify_center()
                        .active(|s| s.opacity(0.65))
                        .on_press(settings)
                        .child(icon(Icon::Settings, 22., ink)),
                ),
        )
        .child(
            scroll()
                .flex_1()
                .test_id("home-list")
                .on_scroll(move |event: &ScrollEvent| scrolled.set(event.offset.y > Points::ZERO))
                .child(
                    view()
                        .pb(move || keyboard_height() + controls_height.get())
                        .child(rows::rows(
                            query,
                            filter,
                            picture.as_deref() == Some("offline"),
                            picture.as_deref() == Some("bots"),
                            open,
                        )),
                ),
        )
        .child(search::controls(query, filter, later, controls_height))
        .child(when(
            move || notice.get(),
            move || {
                set_timeout(Duration::from_secs(2), move || notice.set(false));
                toast()
                    .accessibility_label("Coming later")
                    .on_dismiss_request(move || notice.set(false))
                    .absolute()
                    .top(move || safe_area().top + px(56.))
                    .self_center()
                    .rounded_xl()
                    .bg(ink)
                    .child(
                        button()
                            .accessibility_label("Dismiss")
                            .on_press(move || notice.set(false))
                            .min_h(px(48.))
                            .px_4()
                            .justify_center()
                            .child(text("Coming later").text_color(move || theme().background)),
                    )
            },
        ))
}

fn header(
    title: &'static str,
    back: impl Fn() + 'static,
    session: Option<session::Open>,
) -> impl IntoElement {
    view()
        .bg(design::chrome)
        .border_b_1()
        .border_color(move || theme().border)
        .flex_row()
        .items_center()
        .min_h(px(56.))
        .pr_4()
        .child(
            button()
                .accessibility_label("Back")
                .size(px(48.))
                .items_center()
                .justify_center()
                .active(|s| s.opacity(0.65))
                .on_press(back)
                .child(icon(Icon::Back, 23., ink)),
        )
        .child(
            view()
                .flex_1()
                .child(
                    text(title)
                        .text_size(BODY)
                        .text_color(ink)
                        .font_weight(FontWeight::SEMIBOLD)
                        .number_of_lines(1),
                )
                .children(session.map(model)),
        )
}
fn model(open: session::Open) -> impl IntoElement {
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
    text(model)
        .text_size(SMALL)
        .text_color(quiet)
        .number_of_lines(1)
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
                                .test_id("done")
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
    const LEAD: &str = "label:Ship the offline field guide";

    #[test]
    fn back_keeps_folds_and_scroll() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for(LEAD)?;
        app.press("label:Leads")?;
        app.scroll("id:home-list", px(120.))?;
        let row = "label:Export a route";
        let before = app.screen().layout(row)?.unwrap();
        app.press(row)?;
        app.wait_for("id:composer")?;
        app.press_key("Escape")?;
        app.wait_for(row)?;
        assert_eq!(before, app.screen().layout(row)?.unwrap());
        assert!(!app.screen().matches(LEAD)?);
        app.scroll("id:home-list", px(-119.))?;
        app.scroll("id:home-list", px(-1.))?;
        assert!(app.scroll("id:home-list", px(-1.)).is_err());
        Ok(())
    }

    #[test]
    fn last_result_clears_keyboard_and_filter() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for("label:Search")?;
        app.press("label:Search")?;
        app.press("label:Filter")?;
        app.press("label:studio")?;
        app.type_text("id:search-input", "a")?;
        app.set_environment("keyboard opens", |e| e.keyboard_height = px(336.0))?;
        app.scroll("id:home-list", px(3000.0))?;
        let last = app.screen().layout("label:Save alternate paths")?.unwrap();
        let controls = app.screen().layout("label:Clear filter")?.unwrap();
        assert!(
            !last.clipped && last.bounds.bottom() <= controls.bounds.top(),
            "{last:?} vs {controls:?}"
        );
        Ok(())
    }

    #[test]
    fn same_recording_keeps_separate_messages_and_drafts() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for("label:Pip")?;
        app.press("label:Pip")?;
        app.type_text("id:composer", "Check the trail")?;
        app.press("id:send")?;
        app.wait_for("id:transcript >> text:Check the trail")?;
        app.type_text("id:composer", "Pip draft")?;
        app.press("label:Back")?;
        app.press("label:Export a route")?;
        app.wait_for("text:/one-line change/")?;
        assert_eq!(app.screen().input_text("id:composer")?, Some(""));
        assert!(!app.screen().shows("Check the trail"));
        app.press("label:Back")?;
        app.press("label:Pip")?;
        app.wait_for("id:transcript >> text:Check the trail")?;
        assert_eq!(app.screen().input_text("id:composer")?, Some("Pip draft"));
        Ok(())
    }

    #[test]
    fn search_and_filter() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for("label:Search")?;
        app.press("label:Search")?;
        app.type_text("id:search-input", "ROUTE")?;
        app.wait_for("label:Export a route")?;
        assert!(!app.screen().matches(LEAD)?);
        app.press("label:Filter")?;
        app.press("label:studio")?;
        app.wait_for("label:Clear filter")?;
        assert!(!app.screen().matches("label:Export a route")?);
        app.press("label:Clear filter")?;
        app.wait_for("label:Export a route")
    }

    #[test]
    fn send_two_lines_above_the_keyboard() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for("label:Pip")?;
        app.press("label:Pip")?;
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
        app.wait_for("id:transcript >> text:/Try again\\nwith ties/")?;
        app.wait_for("label:Stop")
    }

    #[test]
    fn double_tap_does_not_stop_a_turn() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for("label:Pip")?;
        app.press("label:Pip")?;
        app.wait_for("id:composer")?;
        app.type_text("id:composer", "Check mixed case")?;
        app.press("id:send")?;
        app.press("id:send")?;
        app.wait_for("label:Stop")
    }

    #[test]
    fn open_and_reopen_at_the_last_reply() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for(LEAD)?;
        let last = "text:/Both sorts agree on all 120,000/";
        let open = |app: &mut Headless| -> Result<(), String> {
            app.press(LEAD)?;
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
        app.press("label:Back")?;
        app.press("label:Pip")?;
        app.wait_for("text:/one-line change/")?;
        app.press_key("Escape")?;
        open(&mut app)
    }

    #[test]
    fn send_from_earlier_in_the_long_recording() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<App>())).unwrap();
        app.wait_for(LEAD)?;
        app.press(LEAD)?;
        app.wait_for("text:/Both sorts agree on all 120,000/")?;
        app.scroll("id:transcript", px(-2400.0))?;
        app.type_text("id:composer", "Check once more")?;
        app.press("id:send")?;
        app.wait_for("id:transcript >> text:Check once more")?;
        app.wait_for("text:/120,000 rows/")?;
        app.press("label:Back")?;
        app.press("label:Pip")?;
        app.wait_for("text:/one-line change/")?;
        assert!(!app.screen().shows("Check once more"));
        app.press("label:Back")?;
        app.press(LEAD)?;
        app.wait_for("id:transcript >> text:Check once more")?;
        app.wait_for_within("label:Send", std::time::Duration::from_secs(10))
    }
}
