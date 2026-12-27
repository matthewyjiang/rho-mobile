//! The composer: rho-ui's card, with thumb-sized controls.

use nsh_base::{button, input, theme};
use nsh_core::prelude::*;

use crate::design::{BODY, Icon, PART, SIBLING, SMALL, icon, ink, quiet};
use crate::session::Open;

pub(crate) fn composer(open: Open) -> impl IntoElement {
    let draft = signal(String::new());
    let send = move || {
        let text = draft.get();
        if !text.trim().is_empty() {
            open.send(text);
            draft.set(String::new());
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
                .multiline(true)
                .value(draft)
                .on_change(move |text: &str| draft.set(text.to_owned()))
                .placeholder("Ask Rho to do something")
                .placeholder_color(|| color(quiet()))
                .caret_color(|| color(ink()))
                .test_id("composer")
                .min_h(px(40.0))
                .max_h(px(140.0))
                .px(SIBLING)
                .py(SIBLING)
                .text_size(BODY)
                .text_color(ink),
        )
        .child(
            view()
                .flex_row()
                .items_center()
                .child(control(Icon::Attach))
                .child(control(Icon::Shield))
                .child(view().flex_1())
                .child(
                    text("Claude Opus 5.5 · High")
                        .text_size(SMALL)
                        .text_color(quiet)
                        .mr(SIBLING),
                )
                .child(
                    button()
                        .test_id("send")
                        .accessibility_label("Send")
                        .active(|s| s.opacity(0.8))
                        .size(px(40.0))
                        .rounded(px(8.0))
                        .items_center()
                        .justify_center()
                        .bg(move || {
                            if empty() {
                                theme().muted
                            } else {
                                theme().primary
                            }
                        })
                        .on_press(send)
                        .child(icon(Icon::Send, 18.0, move || {
                            if empty() {
                                quiet()
                            } else {
                                theme().primary_foreground
                            }
                        })),
                ),
        );
    view().px(px(12.0)).pt(PART).pb(px(12.0)).child(card)
}

/// A quiet icon control, 40 points square.
fn control(which: Icon) -> impl IntoElement {
    view()
        .size(px(40.0))
        .items_center()
        .justify_center()
        .child(icon(which, 18.0, ink))
}
