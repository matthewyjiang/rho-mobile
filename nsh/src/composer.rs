use std::time::Duration;

use nsh_base::{button, input, theme};
use nsh_core::{prelude::*, time};

use crate::design::{BODY, Icon, SIBLING, icon, ink, quiet};
use crate::session::Open;

// NSH's editor uses 300 ms for a double tap. Don't let the second tap cancel the send.
const DOUBLE_TAP: Duration = Duration::from_millis(300);

pub(crate) fn composer(
    open: Open,
    draft: Signal<String>,
    list: ElementRef,
    sessions: Owner,
) -> impl IntoElement {
    let editor = element_ref();
    let height = signal(px(24.0));
    let sent = signal(None::<time::Instant>);
    let empty = move || draft.with(|text| text.trim().is_empty());
    let stop = move || open.running() && empty();
    let label = move || {
        if stop() {
            "Stop"
        } else if open.running() {
            "Steer"
        } else {
            "Send"
        }
    };
    let submit = move || {
        if stop() {
            if sent
                .get()
                .is_none_or(|last| time::now().duration_since(last) >= DOUBLE_TAP)
            {
                open.stop();
            }
        } else if !empty() {
            sessions.run(|| open.send(draft.get()));
            sent.set(Some(time::now()));
            draft.set(String::new());
            editor.commit_composition();
            list.scroll_to_end(false);
        }
    };
    let card = view()
        .flex_row()
        .items_end()
        .p(px(4.0))
        .rounded(px(20.0))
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
                .placeholder("Message")
                .placeholder_color(|| color(quiet()))
                .caret_color(|| color(ink()))
                .test_id("composer")
                .flex_1()
                .h(move || height.get().max(px(24.0)).min(px(120.0)) + px(24.0))
                .px(px(12.0))
                .py(px(12.0))
                .text_size(BODY)
                .text_color(ink),
        )
        .child(
            button()
                .test_id("send")
                .accessibility_label(move || Some(SharedString::from(label())))
                .disabled(move || empty() && !open.running())
                .active(|s| s.opacity(0.8))
                .size(px(48.0))
                .items_center()
                .justify_center()
                .on_press(submit)
                .child(
                    view()
                        .size(px(40.0))
                        .rounded(px(14.0))
                        .items_center()
                        .justify_center()
                        .bg(move || {
                            if stop() {
                                theme().destructive
                            } else if empty() {
                                theme().border
                            } else {
                                theme().primary
                            }
                        })
                        .child(
                            when(stop, || {
                                view()
                                    .size(px(14.0))
                                    .rounded(px(3.0))
                                    .bg(move || theme().background)
                            })
                            .otherwise(move || {
                                icon(Icon::Send, 22.0, move || {
                                    if empty() {
                                        quiet()
                                    } else {
                                        theme().primary_foreground
                                    }
                                })
                            }),
                        ),
                ),
        );
    view()
        .px_4()
        .pt(SIBLING)
        .pb(move || {
            SIBLING
                + if keyboard_height() > px(0.0) {
                    px(0.0)
                } else {
                    safe_area().bottom
                }
        })
        .child(card)
}
