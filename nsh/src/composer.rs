//! The composer: rho-ui's card, with thumb-sized controls.

use nsh_base::{button, input, theme};
use nsh_core::prelude::*;

use crate::design::{BODY, PART, SIBLING, SMALL, ink, quiet};
use crate::session::Open;

pub(crate) fn composer(open: Open, draft: Signal<String>, list: ElementRef) -> impl IntoElement {
    let editor = element_ref();
    let height = signal(px(24.0));
    let send = move || {
        let text = draft.get();
        if !text.trim().is_empty() {
            open.send(text);
            draft.set(String::new());
            editor.commit_composition();
            list.scroll_to_end(false);
        }
    };
    let empty = move || draft.get().trim().is_empty();
    let card = view()
        .w_full()
        .p(SIBLING)
        .gap(PART)
        .rounded(px(12.0))
        .border_1()
        .border_color(move || theme().input)
        .bg(move || theme().secondary)
        .child(
            input()
                .element_ref(&editor)
                .multiline(true)
                .on_content_size_change(move |size: &Size<Points>| height.set(size.height))
                .value(draft)
                .on_change(move |text: &str| draft.set(text.to_owned()))
                .placeholder("Ask Rho to do something")
                .placeholder_color(|| color(quiet()))
                .caret_color(|| color(ink()))
                .test_id("composer")
                .h(move || height.get().max(px(24.0)).min(px(124.0)) + px(16.0))
                .px(SIBLING)
                .py(SIBLING)
                .text_size(BODY)
                .text_color(ink),
        )
        .child(
            view()
                .flex_row()
                .items_center()
                .child(when(
                    move || open.running(),
                    move || {
                        button()
                            .test_id("stop")
                            .h(px(48.0))
                            .px(SIBLING)
                            .justify_center()
                            .on_press(move || open.stop())
                            .child(text("Stop").text_color(move || theme().destructive))
                    },
                ))
                .child(view().flex_1())
                .child(
                    text(move || {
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
                    })
                    .text_size(SMALL)
                    .text_color(quiet)
                    .mr(SIBLING),
                )
                .child(
                    button()
                        .test_id("send")
                        .disabled(empty)
                        .active(|s| s.opacity(0.8))
                        .h(px(48.0))
                        .px(px(12.0))
                        .rounded(px(8.0))
                        .justify_center()
                        .bg(move || {
                            if empty() {
                                theme().muted
                            } else {
                                theme().primary
                            }
                        })
                        .on_press(send)
                        .child(
                            text(move || if open.running() { "Steer" } else { "Send" }).text_color(
                                move || {
                                    if empty() {
                                        quiet()
                                    } else {
                                        theme().primary_foreground
                                    }
                                },
                            ),
                        ),
                ),
        );
    view()
        .px(px(12.0))
        .pt(PART)
        .pb(move || {
            px(12.0)
                + if keyboard_height() > px(0.0) {
                    px(0.0)
                } else {
                    safe_area().bottom
                }
        })
        .child(card)
}
