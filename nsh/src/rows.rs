//! The sidebar below the home header. Search never changes the saved folds.

use crate::design::{BODY, Icon, PART, SIBLING, SMALL, added, icon, quiet, removed};
use crate::fixtures::{self, Mark, Row, State};
use nsh_base::{button, theme};
use nsh_core::prelude::*;

const TITLE: AdaptiveColor = AdaptiveColor::rgb(0x303341, 0xdbdde5);
const WARNING: AdaptiveColor = AdaptiveColor::rgb(0xa35a00, 0xffbd68);

pub fn rows(
    query: Signal<String>,
    filter: Signal<Option<&'static str>>,
    offline: bool,
    many_bots: bool,
    open: impl Fn(&'static str) + Copy + 'static,
) -> impl IntoElement {
    let sections = [
        ("Leads", fixtures::LEADS, signal(false), false),
        ("Sessions", fixtures::SESSIONS, signal(false), false),
        ("Working", fixtures::WORKING, signal(true), true),
        ("Snoozed", fixtures::SNOOZED, signal(true), true),
        ("Settled", fixtures::SETTLED, signal(true), true),
    ];
    dynamic(move || {
        let needle = query.with(|s| s.trim().to_lowercase());
        let filter = filter.get();
        let searching = !needle.is_empty() || filter.is_some();
        let matches = |title: &str| title.to_lowercase().contains(&needle);
        let mut list = view();
        if offline && !searching {
            list = list.child(offline_notice());
        }
        if filter.is_none() {
            let faces = [
                asset!("rows/cat.svg"),
                asset!("rows/cloud.svg"),
                asset!("rows/chat.svg"),
                asset!("rows/sprout.svg"),
            ];
            for (&(name, unread), face) in fixtures::BOTS.iter().zip(faces).take(if many_bots {
                fixtures::BOTS.len()
            } else {
                1
            }) {
                if matches(name) {
                    list = list.child(bot(name, unread, face, open));
                }
            }
        }
        for (name, rows, folded, compact) in sections {
            if !searching {
                list = list.child(heading(name, rows.len(), folded));
                if folded.get() {
                    continue;
                }
            }
            for &(title, project, state) in rows {
                if matches(title)
                    && filter.is_none_or(|f| f == project.name || f == project.machine)
                {
                    list = list.child(session(
                        (title, project, state),
                        compact && !searching,
                        open,
                    ));
                }
            }
        }
        list
    })
}

fn scale(size: Points) -> Points {
    size * font_scale().max(1.)
}

fn heading(name: &'static str, count: usize, folded: Signal<bool>) -> impl IntoElement {
    let arrow = if folded.get() {
        Icon::Folded
    } else {
        Icon::Open
    };
    button()
        .accessibility_label(name)
        .on_press(move || folded.update(|v| *v = !*v))
        .min_h(scale(px(44.0)))
        .px(px(16.0))
        .flex_row()
        .items_center()
        .gap(scale(PART))
        .child(
            text(format!("{name} · {count}"))
                .text_size(SMALL)
                .text_color(quiet),
        )
        .child(icon(arrow, 12. * font_scale(), quiet))
}

fn bot(
    name: &'static str,
    unread: bool,
    face: ImageAsset,
    open: impl Fn(&'static str) + 'static,
) -> impl IntoElement {
    let row = button()
        .accessibility_label(name)
        .on_press(move || open(name))
        .min_h(scale(px(60.0)))
        .px(px(16.0))
        .flex_row()
        .items_center()
        .gap(scale(SIBLING))
        .child(image(face).size(scale(px(48.0))))
        .child(
            text(name)
                .text_size(BODY)
                .text_color(TITLE)
                .truncate()
                .flex_1(),
        );
    if unread {
        row.child(
            view()
                .size(scale(SIBLING))
                .rounded(scale(PART))
                .bg(|| theme().ring)
                .label("Unread"),
        )
    } else {
        row
    }
}

fn session(
    (title, project, state): Row,
    compact: bool,
    open: impl Fn(&'static str) + 'static,
) -> impl IntoElement {
    let row = button()
        .accessibility_label(title)
        .on_press(move || open(title))
        .px(px(16.0));
    let title = text(title)
        .text_size(BODY)
        .font_weight(FontWeight::MEDIUM)
        .text_color(TITLE)
        .truncate();
    let mark = project_mark(project.mark);
    if compact {
        return row
            .min_h(scale(px(44.0)))
            .flex_row()
            .items_center()
            .gap(scale(SIBLING))
            .child(view().opacity(0.4).child(mark))
            .child(title.flex_1())
            .child(status(state));
    }
    let machine = if project.machine == "studio" {
        asset!("rows/server.svg")
    } else {
        asset!("rows/laptop.svg")
    };
    row.min_h(scale(px(60.0)))
        .flex_col()
        .justify_center()
        .gap(scale(PART))
        .child(title)
        .child(
            view()
                .flex_row()
                .items_center()
                .gap(scale(SIBLING))
                .child(mark)
                .child(
                    text(project.name)
                        .max_w(relative(1. / 3.))
                        .text_size(SMALL)
                        .text_color(quiet)
                        .truncate(),
                )
                .child(
                    view()
                        .flex_1()
                        .flex_row()
                        .items_center()
                        .gap(scale(PART))
                        .child(
                            image(machine)
                                .flex_shrink_0()
                                .size(scale(SMALL))
                                .tint_color(quiet),
                        )
                        .child(
                            text(project.machine)
                                .flex_1()
                                .text_size(SMALL)
                                .text_color(quiet)
                                .truncate(),
                        ),
                )
                .child(status(state)),
        )
}

fn project_mark(mark: Mark) -> impl IntoElement {
    let tile = view()
        .size(scale(px(18.0)))
        .flex_shrink_0()
        .items_center()
        .justify_center()
        .rounded(scale(PART))
        .border(px(1.))
        .border_color(|| theme().border);
    match mark {
        Mark::Atlas => tile.child(image(asset!("rows/atlas.svg")).size(scale(BODY))),
        Mark::Trails => tile.child(image(asset!("rows/trails.svg")).size(scale(BODY))),
        Mark::Initials(letters, light, dark) => {
            let color = AdaptiveColor::rgb(light, dark);
            tile.bg(color.opacity(0.06))
                .border_color(color.opacity(0.2))
                .child(
                    text(letters)
                        .text_size(px(9.))
                        .font_weight(FontWeight::MEDIUM)
                        .text_color(color),
                )
        }
    }
}

fn status(state: State) -> impl IntoElement {
    let (label, glyph, color) = match state {
        State::Working => ("Working", Some(asset!("rows/circle-dashed.svg")), quiet()),
        State::Waiting => ("Waiting", Some(asset!("rows/hourglass.svg")), quiet()),
        State::NeedsYou => ("Needs you", Some(asset!("rows/info.svg")), WARNING),
        State::Failed => ("Failed", Some(asset!("icons/circle-x.svg")), removed()),
        State::Done => ("Done", Some(asset!("rows/circle-check.svg")), added()),
        State::Age(age) => (age, None, quiet()),
    };
    view()
        .flex_row()
        .items_center()
        .gap(scale(PART))
        .flex_shrink_0()
        .children(glyph.map(|asset| image(asset).size(scale(SMALL)).tint_color(color)))
        .child(text(label).text_size(SMALL).text_color(color))
}

fn offline_notice() -> impl IntoElement {
    view()
        .min_h(scale(px(60.0)))
        .flex_row()
        .items_center()
        .px(px(16.))
        .gap(scale(SIBLING))
        .child(
            image(asset!("rows/circle-dashed.svg"))
                .size(scale(px(16.)))
                .tint_color(quiet),
        )
        .child(
            text("Reconnecting to studio · offline 38s")
                .text_size(SMALL)
                .text_color(quiet)
                .flex_1(),
        )
        .child(
            image(asset!("rows/rotate-cw.svg"))
                .size(scale(px(18.)))
                .tint_color(quiet),
        )
}
