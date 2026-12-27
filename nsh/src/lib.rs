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
    let open = session::open();
    app_window().id("main").content(move || {
        view()
            .flex_1()
            .bg(move || nsh_base::theme().background)
            .pt_safe_area()
            .pb_keyboard()
            .child(header(open.title))
            .child(transcript::transcript(open.timeline))
            .child(composer::composer(open))
    })
}

fn header(title: &'static str) -> impl IntoElement {
    view()
        .flex_row()
        .items_center()
        .h(px(44.0))
        .px_4()
        .gap(SIBLING)
        .bg(design::chrome)
        .border_b_1()
        .border_color(move || nsh_base::theme().border)
        .child(icon(Icon::Panel, 18.0, quiet))
        .child(text("tally").text_size(px(14.0)).text_color(quiet))
        .child(text("/").text_size(px(14.0)).text_color(quiet))
        .child(
            text(title)
                .flex_1()
                .number_of_lines(1)
                .text_size(px(14.0))
                .text_color(ink),
        )
        .child(icon(Icon::More, 18.0, ink))
}
