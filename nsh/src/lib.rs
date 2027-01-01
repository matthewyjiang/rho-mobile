//! rho's phone home and live sessions on Native Shell.

mod bot_chat;
mod cards;
mod composer;
mod design;

mod live;
mod machines;
mod pair;
#[cfg(target_os = "ios")]
mod phone;
mod rows;
mod search;
mod session;
mod settings;
mod transcript;

use design::{BODY, GROUP, Icon, REPLY_RISE, SIBLING, SMALL, SWAP_MS, XSMALL, icon, ink, quiet};
use nsh_base::{SheetEvent, button, sheet, theme};
use nsh_core::element::desktop::window as app_window;
use nsh_core::prelude::*;

/// The app's UI set (`nsh.json` `"rust"`).
#[native_module("app-nsh/native")]
fn native(registry: &mut Registry) {
    registry.register::<App>();
    registry.assets(assets!());
}

use nsh_base::{nav_page, nav_stack, toast};
use std::{collections::HashMap, time::Duration};

#[derive(Clone, Copy, PartialEq)]
enum Page {
    Session(Signal<String>, session::Open),
    Settings,
}

/// The phone home and its open session.
#[component]
pub fn App() -> impl IntoElement {
    startup(machines::load)
}

fn startup(load: impl Fn() -> Result<machines::Listing, ()> + Copy + 'static) -> impl IntoElement {
    app_window().id("main").content(move || {
        let retry = signal(false);
        dynamic(move || {
            retry.get();
            untracked(|| match load() {
                Ok(saved) => application(saved).into_element(),
                Err(()) => {
                    pair::unreadable(move || retry.update(|value| *value = !*value)).into_element()
                }
            })
        })
    })
}

fn application(saved: machines::Listing) -> impl IntoElement {
    let live = live::Live::start(saved);
    provide_context(live);
    let owner = Owner::current();
    let sessions = stored(HashMap::new());
    let page = signal(None);
    let pair = pair::Pair::new();
    let query = signal(String::new());
    let filter = signal(None::<search::Filter>);
    let closing = stored(None::<Spawned<()>>);
    let opening = signal(false);
    let open = move |row: rho_mobile_core::ListRow| {
        if row.heard_only || page.get().is_some() || opening.get() {
            return;
        }
        opening.set(true);
        dismiss_keyboard();
        owner.run(|| {
            spawn(async move {
                if let Some(task) = closing.with(Option::take) {
                    task.await;
                }
                opening.set(false);
                let client = live.client.get();
                let machine = row.machine;
                let Some(pairing) = client.machine_pairing(&machine) else {
                    return;
                };
                use rho_mobile_core::ListBotKind;
                let Ok(id) = (match row.bot {
                    Some(ListBotKind::Chat { id, .. }) => client.open_bot(&machine, id).await,
                    Some(ListBotKind::Channel {
                        open_channel_id: Some(channel),
                        owner,
                    }) => client.open_bot_channel(&machine, &channel, owner).await,
                    _ => Ok(row.id),
                }) else {
                    return;
                };
                if page.get().is_some() || client.machine_pairing(&machine) != Some(pairing) {
                    return;
                }
                let open = sessions.with(|map| {
                    *map.entry((pairing, machine.clone(), id.clone()))
                        .or_insert_with(|| {
                            session::Open::new(live.client, machine.clone(), id.clone())
                        })
                });
                client.on_screen(&machine, &id);
                live.open.set(Some(open));
                page.set(Some(Page::Session(signal(row.title), open)));
                open.attach().await;
            });
        });
    };
    let settings = move || {
        dismiss_keyboard();
        page.set(Some(Page::Settings));
    };
    let back = move || {
        if let Some(open) = live.open.get() {
            live.client.get().off_screen();
            live.open.set(None);
            closing.with(|task| *task = Some(owner.run(|| spawn(open.close()))));
        }
        page.set(None);
    };
    nav_stack()
        .flex_1()
        .child(
            nav_page()
                .header_visible(false)
                .child(home(open, settings, pair, query, filter)),
        )
        .child(when(
            move || page.get().is_some(),
            move || {
                let body = view().flex_1().bg(move || theme().background);
                let body = match page.get_untracked().unwrap() {
                    Page::Session(title, open) => {
                        let list = element_ref();
                        let session_title = move || {
                            live.sessions
                                .with(|list| {
                                    list.rows
                                        .iter()
                                        .find(|r| open.matches(&r.machine, &r.id))
                                        .map(|r| SharedString::from(r.title.clone()))
                                })
                                .unwrap_or_else(|| SharedString::from(title.get()))
                        };
                        body.pb_keyboard()
                            .child(header(session_title, back, Some(open)))
                            .child(transcript::transcript(open, list))
                            .child(cards::cards(open))
                            .child(session_footer(open, list, owner))
                    }
                    Page::Settings => body
                        .bg(design::chrome)
                        .pb(move || safe_area().bottom)
                        .child(header("Settings", back, None))
                        .child(pair.settings(live)),
                };
                nav_page()
                    .header_visible(false)
                    .on_dismiss(back)
                    .child(body)
            },
        ))
        .child(pair.page(live, move || {
            query.set(String::new());
            filter.set(None);
            back();
        }))
}

fn session_footer(open: session::Open, list: ElementRef, owner: Owner) -> impl IntoElement {
    let queued = move || open.timeline.with(|t| t.as_ref()?.composing.queued.clone());
    view()
        .child(when(
            move || queued().is_some(),
            move || {
                view()
                    .flex_row()
                    .items_center()
                    .gap(SIBLING)
                    .mx_4()
                    .mt(SIBLING)
                    .px(GROUP)
                    .py(SIBLING)
                    .rounded(px(12.0))
                    .border_1()
                    .border_color(|| theme().border)
                    .bg(|| theme().secondary)
                    .child(
                        text("Queued")
                            .text_size(XSMALL)
                            .font_weight(FontWeight::SEMIBOLD)
                            .text_color(quiet)
                            .flex_shrink_0(),
                    )
                    .child(
                        text(move || queued().unwrap_or_default().replace(['\r', '\n'], " "))
                            .flex_1()
                            .min_w(px(0.0))
                            .text_size(SMALL)
                            .text_color(ink)
                            .truncate(),
                    )
            },
        ))
        .child(when(
            move || !open.error.get().is_empty(),
            move || {
                view()
                    .test_id("session-error")
                    .flex_row()
                    .items_center()
                    .gap(SIBLING)
                    .px_4()
                    .py(SIBLING)
                    .child(icon(Icon::Failed, 16.0, || theme().destructive))
                    .child(
                        text(move || open.error.get())
                            .flex_1()
                            .min_w(px(0.0))
                            .text_size(SMALL)
                            .text_color(|| theme().destructive),
                    )
            },
        ))
        .child(
            when(
                move || open.writable(),
                move || composer::composer(open, list, owner),
            )
            .otherwise(|| {
                view().h(move || {
                    if keyboard_height() > px(0.0) {
                        px(0.0)
                    } else {
                        safe_area().bottom
                    }
                })
            }),
        )
}

fn home(
    open: impl Fn(rho_mobile_core::ListRow) + Copy + 'static,
    settings: impl Fn() + Copy + 'static,
    pair: pair::Pair,
    query: Signal<String>,
    filter: Signal<Option<search::Filter>>,
) -> impl IntoElement {
    let owner = Owner::current();
    let notice = signal(false);
    let notice_timer = stored(None::<Spawned<()>>);
    let dismiss_notice = move || {
        if let Some(task) = notice_timer.with(Option::take) {
            task.cancel();
        }
        notice.set(false);
    };
    let later = move || {
        if let Some(task) = notice_timer.with(Option::take) {
            task.cancel();
        }
        notice.set(true);
        notice_timer.with(|slot| {
            *slot =
                Some(owner.run(|| set_timeout(Duration::from_secs(2), move || notice.set(false))));
        });
    };
    let controls_height = signal(Points::ZERO);
    let scrolled = signal(false);
    let live = use_context::<live::Live>().unwrap();
    effect(move || live.client.get().search(&query.get()));
    effect(move || {
        live.client.get().filter(match filter.get() {
            Some(search::Filter::Machine { id, .. }) => Some(id),
            _ => None,
        })
    });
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
        .child(rows::connections(live))
        .child(
            when(
                move || live.machines().with(Vec::is_empty),
                move || pair.empty(),
            )
            .otherwise(move || {
                view()
                    .flex_1()
                    .child(rows::rows(query, filter, open, controls_height, scrolled))
                    .child(search::controls(query, filter, later, controls_height))
            }),
        )
        .child(when(
            move || notice.get(),
            move || {
                let mut item = toast()
                    .accessibility_label("Coming later")
                    .on_dismiss_request(dismiss_notice)
                    .absolute()
                    .bottom(move || keyboard_height() + controls_height.get() + SIBLING)
                    .self_center()
                    .rounded_xl()
                    .shadow_md()
                    .bg(ink)
                    .child(
                        button()
                            .accessibility_label("Dismiss")
                            .on_press(dismiss_notice)
                            .min_h(px(48.))
                            .px_4()
                            .justify_center()
                            .child(text("Coming later").text_color(move || theme().background)),
                    );
                if !reduce_motion() {
                    item = item.bind_motion(
                        &motion().entering(
                            MotionSpec::new(KeyframeTiming::new(SWAP_MS))
                                .values(MotionChannel::TranslateY, [REPLY_RISE, 0.0])
                                .values(MotionChannel::Opacity, [0.0, 1.0]),
                        ),
                    );
                }
                item
            },
        ))
}

fn header(
    title: impl IntoReactive<SharedString>,
    back: impl Fn() + 'static,
    session: Option<session::Open>,
) -> impl IntoElement {
    view()
        .test_id("session-header")
        .bg(design::chrome)
        .pt_safe_area()
        .border_b_1()
        .border_color(move || theme().border)
        .child(
            view()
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
                        .min_w(px(0.0))
                        .py(px(6.0))
                        .child(
                            text(title)
                                .text_size(BODY)
                                .text_color(ink)
                                .font_weight(FontWeight::SEMIBOLD)
                                .number_of_lines(1),
                        )
                        .children(session.map(model)),
                )
                .children(session.map(bot_chat::details)),
        )
}
fn model(open: session::Open) -> impl IntoElement {
    let model = move || {
        if let Some(name) = open.settings.with(|settings| {
            let s = settings.as_ref()?;
            Some(match s.reasoning {
                Some(level) => format!("{} · {}", s.model.label, level.label()),
                None => s.model.label.clone(),
            })
        }) {
            return name;
        }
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
                .max_h(move || window().height - safe_area().top - keyboard_height() - SIBLING)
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
                        .gap(SIBLING)
                        .border_b_1()
                        .border_color(move || theme().border)
                        .child(
                            text(title)
                                .text_size(BODY)
                                .font_weight(FontWeight::SEMIBOLD)
                                .text_color(ink)
                                .flex_1()
                                .min_w(px(0.0))
                                .number_of_lines(1),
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
    use rho_mobile_core::FakeMachine;

    #[derive(Clone, PartialEq, Props)]
    struct TestProps {
        address: String,
        token: String,
        other: Option<String>,
    }

    #[component]
    fn TestApp(props: TestProps) -> impl IntoElement {
        let props = stored(props);
        startup(move || {
            let props = props.with(|props| props.clone());
            let saved = [("Desk", Some(props.address)), ("Laptop", props.other)]
                .into_iter()
                .filter_map(|(name, addr)| {
                    Some((
                        machines::SavedMachine {
                            id: name.into(),
                            address: addr?,
                            label: name.into(),
                        },
                        machines::Token::Kept(props.token.clone()),
                    ))
                })
                .collect();
            Ok(saved)
        })
    }
    pub(super) fn phone(machine: &FakeMachine, second: Option<&FakeMachine>) -> Headless {
        let first = machine.machine("Desk".into());
        let other = second.map(|m| m.machine("Laptop".into()).address);
        Headless::start(EngineConfig::new(Root::new::<TestApp>(move || TestProps {
            address: first.address.clone(),
            token: first.token.clone(),
            other: other.clone(),
        })))
        .unwrap()
    }
    #[test]
    fn unreadable_roster_names_its_machine_and_still_allows_sending() -> Result<(), String> {
        let desk = FakeMachine::unreadable_bots();
        desk.save_session("atlas", "Chart routes");
        let mut app = phone(&desk, None);
        app.wait_for("text:Can't read bots on Desk.")?;
        app.wait_for("label:Chart routes")?;
        app.press("label:Chart routes")?;
        app.wait_for("id:composer")?;
        app.type_text("id:composer", "flaky")?;
        app.press("id:send")?;
        app.wait_for("label:Stop")?;
        assert_eq!(desk.prompts("atlas"), 1);
        Ok(())
    }

    #[test]
    fn filter_and_return_to_list() -> Result<(), String> {
        let desk = FakeMachine::start();
        let laptop = FakeMachine::start();
        desk.save_session("atlas", "Chart routes");
        laptop.save_session("trails", "Compare routes");
        let mut app = phone(&desk, Some(&laptop));
        app.wait_for("label:Search")?;
        app.press("label:Search")?;
        app.type_text("id:search-input", "routes")?;
        app.wait_for("label:Chart routes")?;
        app.wait_for("label:Compare routes")?;
        app.press("label:Filter")?;
        app.press("label:Laptop")?;
        app.wait_for_gone("label:Chart routes", Duration::from_secs(5))?;
        app.press("label:Compare routes")?;
        app.wait_for("id:composer")?;
        app.type_text("id:composer", "Later")?;
        app.press("label:Back")?;
        app.wait_for("label:Compare routes")?;
        app.wait_until("detach", Duration::from_secs(5), |_| {
            laptop.followers("trails") == 0
        })?;
        assert!(!app.screen().matches("label:Chart routes")?);
        app.press("label:Compare routes")?;
        app.wait_for("id:composer")?;
        assert_eq!(app.screen().input_text("id:composer")?, Some("Later"));
        Ok(())
    }
    #[test]
    fn send_steer_stop_and_resume() -> Result<(), String> {
        let machine = FakeMachine::start();
        machine.save_session("atlas", "Chart routes");
        let mut app = phone(&machine, None);
        app.wait_for("label:Chart routes")?;
        app.press("label:Chart routes")?;
        app.wait_for("id:composer")?;
        app.type_text("id:composer", "flaky")?;
        app.press("id:send")?;
        app.wait_for("label:Stop")?;
        assert_eq!(machine.prompts("atlas"), 1);
        app.type_text("id:composer", "wait")?;
        app.press("id:send")?;
        app.wait_for("label:Stop")?;
        assert_eq!(machine.steer_texts("atlas"), ["wait"]);
        app.wait(Duration::from_millis(350))?;
        app.press("id:send")?;
        app.wait_for("label:Send")?;
        app.type_text("id:composer", "My draft")?;
        app.set_environment("background", |e| {
            e.lifecycle = nsh_core::platform::Lifecycle::Background
        })?;
        app.wait_until("suspended", Duration::from_secs(5), |_| {
            machine.followers("atlas") == 0
        })?;
        app.set_environment("foreground", |e| {
            e.lifecycle = nsh_core::platform::Lifecycle::Active
        })?;
        app.wait_until("attached", Duration::from_secs(5), |_| {
            machine.followers("atlas") == 1
        })?;
        assert_eq!(app.screen().input_text("id:composer")?, Some("My draft"));
        Ok(())
    }

    #[test]
    fn a_lost_reply_does_not_start_a_second_turn() -> Result<(), String> {
        let machine = FakeMachine::start();
        machine.save_session("atlas", "Chart routes");
        let mut app = phone(&machine, None);
        app.wait_for("label:Chart routes")?;
        app.press("label:Chart routes")?;
        app.wait_for("id:composer")?;
        machine.hold_prompts();
        app.type_text("id:composer", "flaky")?;
        app.press("id:send")?;
        let start = std::time::Instant::now();
        while !machine.prompt_waiting() {
            assert!(start.elapsed() < Duration::from_secs(5));
            app.next_batch(Duration::from_millis(10));
        }
        machine.lose_prompt_reply();
        app.wait_for_within("label:Stop", Duration::from_secs(60))?;
        assert_eq!(machine.prompts("atlas"), 1);
        assert_eq!(app.screen().input_text("id:composer")?, Some(""));
        Ok(())
    }

    #[test]
    fn history_keeps_the_visible_question_in_place() -> Result<(), String> {
        let machine = FakeMachine::start_history();
        machine.hold_history();
        let mut app = phone(&machine, None);
        app.wait_for("label:Settled")?;
        app.press("label:Settled")?;
        app.wait_for("label:History")?;
        app.press("label:History")?;
        app.wait_for("id:composer")?;
        app.scroll("id:transcript", px(-100000.))?;
        app.wait_until("earlier page", Duration::from_secs(5), |_| {
            machine.history_waiting()
        })?;
        let (selector, before) = (1..60)
            .find_map(|i| {
                let selector = format!("text:Question {i}: what does this do?");
                let layout = app.screen().layout(&selector).ok()??;
                (!layout.clipped).then_some((selector, layout.bounds.top()))
            })
            .expect("a visible question");
        machine.release_history();
        app.next_change(Duration::from_secs(5))?;
        app.wait_for(&selector)?;
        assert_eq!(
            app.screen().layout(&selector)?.unwrap().bounds.top(),
            before
        );
        Ok(())
    }

    #[test]
    fn session_header_covers_status_bar_and_error_clears_bottom_safe_area() -> Result<(), String> {
        let machine = FakeMachine::start();
        machine.save_session("atlas", "Chart routes");
        let mut app = phone(&machine, None);
        app.set_viewport(Size {
            width: px(393.),
            height: px(852.),
        })?;
        app.set_environment("safe-area", |e| {
            e.safe_area = Edges {
                top: px(59.),
                right: px(0.),
                bottom: px(34.),
                left: px(0.),
            };
        })?;
        app.wait_for("label:Chart routes")?;
        app.press("label:Chart routes")?;
        app.wait_for("id:composer")?;
        let header_bounds = app.screen().layout("id:session-header")?.unwrap().bounds;
        assert_eq!(header_bounds.top(), px(0.));
        assert!(header_bounds.size.height >= px(56.));
        app.type_text("id:composer", "lost")?;
        app.press("id:send")?;
        app.wait_for_gone("id:composer", Duration::from_secs(5))?;
        let transcript_bounds = app.screen().layout("id:transcript")?.unwrap().bounds;
        assert!(
            transcript_bounds.bottom() <= px(852. - 34.),
            "read-only transcript intrudes into bottom safe area: {transcript_bounds:?}"
        );
        Ok(())
    }

    #[component]
    fn DetachedSession() -> impl IntoElement {
        let open = session::Open::new(
            signal_with(
                std::sync::Arc::new(rho_mobile_core::Client::new()),
                SignalEquals::Never,
            ),
            "desk".into(),
            "atlas".into(),
        );
        open.apply(rho_mobile_core::ClientEvent::SessionDetached {
            machine: "desk".into(),
            session: "atlas".into(),
            reason: rho_mobile_core::DetachReason::Failed {
                message: "session closed: lost".into(),
            },
        });
        view()
            .flex_1()
            .bg(move || theme().background)
            .pb_keyboard()
            .child(header("Chart routes", || {}, Some(open)))
            .child(view().flex_1())
            .child(session_footer(open, element_ref(), Owner::current()))
    }

    #[test]
    fn session_error_banner_clears_bottom_safe_area_when_detached() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<DetachedSession>())).unwrap();
        app.set_viewport(Size {
            width: px(393.),
            height: px(852.),
        })?;
        app.set_environment("safe-area", |e| {
            e.safe_area = Edges {
                top: px(59.),
                right: px(0.),
                bottom: px(34.),
                left: px(0.),
            };
        })?;
        app.wait_for("id:session-error")?;
        app.wait_for("text:session closed: lost")?;
        let error_bounds = app.screen().layout("id:session-error")?.unwrap().bounds;
        assert!(
            error_bounds.bottom() <= px(852. - 34.),
            "error banner intrudes into bottom safe area: {error_bounds:?}"
        );
        Ok(())
    }

    #[test]
    fn coming_later_toast_resets_its_timer_on_repeat_taps() -> Result<(), String> {
        let machine = FakeMachine::start();
        machine.save_session("atlas", "Chart routes");
        let mut app = phone(&machine, None);
        app.wait_for("label:New session")?;
        app.press("label:New session")?;
        app.wait_for("text:Coming later")?;
        app.wait(Duration::from_millis(1200))?;
        app.press("label:New session")?;
        app.wait(Duration::from_millis(1200))?;
        assert!(app.screen().matches("text:Coming later")?);
        app.wait_for_gone("text:Coming later", Duration::from_secs(3))?;
        Ok(())
    }
}
