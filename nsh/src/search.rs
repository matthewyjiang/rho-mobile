//! Floating home controls. Cancel ends title search, not the selected filter.

use nsh_base::{button, input, theme};
use nsh_core::prelude::*;

use crate::design::{BODY, GROUP, Icon, PART, SIBLING, SMALL, chrome, icon, ink, quiet};
use crate::live::Live;
#[derive(Clone, PartialEq)]
pub enum Filter {
    Machine { id: String, label: String },
    Project(String),
}
impl Filter {
    fn label(self) -> String {
        match self {
            Self::Machine { label, .. } | Self::Project(label) => label,
        }
    }
}

const HEIGHT: Points = px(54.0);

fn pill_height() -> Points {
    HEIGHT.max(BODY * font_scale() + GROUP)
}

pub fn controls(
    query: Signal<String>,
    filter: Signal<Option<Filter>>,
    later: impl Fn() + Copy + 'static,
    height: Signal<Points>,
) -> impl IntoElement {
    let searching = signal(false);
    let showing = signal(false);
    view()
        .absolute()
        .pointer_events(PointerEvents::BoxNone)
        .left(px(0.0))
        .right(px(0.0))
        .bottom(keyboard_height)
        .on_layout(move |frame: &Bounds<Points>| height.set(frame.size.height))
        .px_4()
        .pt(|| px(31.0) * font_scale().clamp(1.0, 1.5))
        .pb(|| {
            if keyboard_height() > px(0.0) {
                GROUP
            } else {
                safe_area().bottom + px(19.0)
            }
        })
        .bg_linear(deg(180.0))
        .gradient_from(|| chrome().opacity(0.0))
        .gradient_via(|| chrome().opacity(0.91))
        .gradient_to(chrome)
        .child(
            when(
                move || searching.get(),
                move || editor(query, filter, searching, showing),
            )
            .otherwise(move || {
                view()
                    .flex_row()
                    .items_center()
                    .gap(GROUP)
                    .child(
                        card()
                            .flex_1()
                            .min_w(px(0.0))
                            .child(
                                button()
                                    .accessibility_label("Search")
                                    .flex_1()
                                    .min_w(px(0.0))
                                    .min_h(pill_height)
                                    .flex_row()
                                    .items_center()
                                    .pl_4()
                                    .pr(SIBLING)
                                    .gap_2()
                                    .active(|s| s.opacity(0.7))
                                    .on_press(move || searching.set(true))
                                    .child(icon(Icon::Search, 20.0, quiet))
                                    .child(
                                        text(move || {
                                            SharedString::from(
                                                filter
                                                    .get()
                                                    .map(Filter::label)
                                                    .unwrap_or_else(|| "Search".into()),
                                            )
                                        })
                                        .flex_1()
                                        .min_w(px(0.0))
                                        .number_of_lines(1)
                                        .truncate()
                                        .text_size(BODY)
                                        .text_color(
                                            move || {
                                                if filter.get().is_some() {
                                                    ink()
                                                } else {
                                                    quiet()
                                                }
                                            },
                                        ),
                                    ),
                            )
                            .child(when(
                                move || filter.get().is_some(),
                                move || clear("Clear filter", move || filter.set(None)),
                            )),
                    )
                    .child(
                        card().child(
                            button()
                                .accessibility_label("New session")
                                .w(pill_height)
                                .h(pill_height)
                                .items_center()
                                .justify_center()
                                .active(|s| s.opacity(0.7))
                                .on_press(later)
                                .child(icon(Icon::Edit, 24.0, || theme().primary)),
                        ),
                    )
            }),
        )
        .child(crate::panel(showing, "Filter", choices(filter, showing)))
}

fn card() -> View {
    view()
        .flex_row()
        .items_center()
        .rounded(px(19.0))
        .shadow_md()
        .border_1()
        .border_color(|| theme().border)
        .bg(|| {
            if dark() {
                theme().muted
            } else {
                theme().background
            }
        })
}

fn clear(label: &'static str, action: impl Fn() + 'static) -> impl IntoElement {
    button()
        .accessibility_label(label)
        .size(px(46.0))
        .items_center()
        .justify_center()
        .active(|s| s.opacity(0.7))
        .on_press(action)
        .child(
            image(asset!("icons/circle-x.svg"))
                .size(px(17.0))
                .tint_color(quiet),
        )
}

fn editor(
    query: Signal<String>,
    filter: Signal<Option<Filter>>,
    searching: Signal<bool>,
    showing: Signal<bool>,
) -> impl IntoElement {
    let field = element_ref();
    let stacked = computed(|| font_scale() >= 1.6);
    dynamic(move || {
        let stacked = stacked.get();
        untracked(move || {
            let search_card = card()
                .when(!stacked, |v| v.flex_1().min_w(px(0.0)))
                .when(stacked, |v| v.w_full())
                .flex_col()
                .child(when(
                    move || filter.get().is_some(),
                    move || {
                        view()
                            .w_full()
                            .flex_row()
                            .items_center()
                            .pl_4()
                            .child(
                                text(move || {
                                    SharedString::from(
                                        filter.get().map(Filter::label).unwrap_or_default(),
                                    )
                                })
                                .flex_1()
                                .min_w(px(0.0))
                                .number_of_lines(1)
                                .truncate()
                                .text_size(SMALL)
                                .text_color(ink),
                            )
                            .child(clear("Clear filter", move || filter.set(None)))
                    },
                ))
                .child(
                    view()
                        .w_full()
                        .flex_row()
                        .items_center()
                        .pl(px(14.0))
                        .pr(SIBLING)
                        .gap(SIBLING)
                        .child(icon(Icon::Search, 19.0, quiet))
                        .child(
                            input()
                                .element_ref(&field)
                                .test_id("search-input")
                                .label("Search")
                                .auto_focus(true)
                                .auto_capitalize(AutoCapitalize::None)
                                .return_key_type(ReturnKeyType::Search)
                                .value(query)
                                .on_change(move |s: &str| query.set(s.to_owned()))
                                .placeholder("Search")
                                .placeholder_color(|| color(quiet()))
                                .caret_color(|| color(theme().primary))
                                .flex_1()
                                .min_w(px(0.0))
                                .h(pill_height)
                                .text_size(BODY)
                                .text_color(ink),
                        )
                        .child(when(
                            move || query.with(|s| !s.is_empty()),
                            move || {
                                clear("Clear search", move || {
                                    query.set(String::new());
                                    field.commit_composition();
                                    field.focus();
                                })
                            },
                        )),
                );
            let filter_card = card().when(stacked, |v| v.flex_1().min_w(px(0.0))).child(
                button()
                    .accessibility_label("Filter")
                    .min_h(pill_height)
                    .when(stacked, |b| b.flex_1().px(GROUP).gap(SIBLING))
                    .when(!stacked, |b| b.w(pill_height))
                    .flex_row()
                    .items_center()
                    .justify_center()
                    .active(|s| s.opacity(0.7))
                    .on_press(move || {
                        field.blur();
                        showing.set(true);
                    })
                    .child(
                        image(asset!("search/list-filter.svg"))
                            .size(px(22.0))
                            .flex_shrink_0()
                            .tint_color(|| theme().primary),
                    )
                    .when(stacked, |b| {
                        b.child(
                            text("Filter")
                                .text_size(BODY)
                                .font_weight(FontWeight::MEDIUM)
                                .text_color(|| theme().primary)
                                .number_of_lines(1),
                        )
                    }),
            );
            let cancel_card = card().when(stacked, |v| v.flex_1().min_w(px(0.0))).child(
                button()
                    .accessibility_label("Cancel")
                    .min_h(pill_height)
                    .min_w(px(44.0))
                    .when(stacked, |b| b.flex_1())
                    .items_center()
                    .justify_center()
                    .px(GROUP)
                    .active(|s| s.opacity(0.7))
                    .on_press(move || {
                        query.set(String::new());
                        field.blur();
                        searching.set(false);
                    })
                    .child(
                        text("Cancel")
                            .text_size(BODY)
                            .font_weight(FontWeight::MEDIUM)
                            .text_color(|| theme().primary)
                            .number_of_lines(1),
                    ),
            );
            if stacked {
                view().flex_col().gap(SIBLING).child(search_card).child(
                    view()
                        .flex_row()
                        .items_center()
                        .gap(SIBLING)
                        .child(filter_card)
                        .child(cancel_card),
                )
            } else {
                view()
                    .flex_row()
                    .items_center()
                    .gap(px(10.0))
                    .child(search_card)
                    .child(filter_card)
                    .child(cancel_card)
            }
        })
    })
}

fn choices(filter: Signal<Option<Filter>>, showing: Signal<bool>) -> impl IntoElement {
    let live = use_context::<Live>().unwrap();
    dynamic(move || {
        let machines = live.machines().with(|rows| {
            rows.iter()
                .map(|r| Filter::Machine {
                    id: r.saved.id.clone(),
                    label: r.saved.label.clone(),
                })
                .collect::<Vec<_>>()
        });
        let projects = live.sessions.with(|s| {
            s.rows
                .iter()
                .flat_map(|row| row.projects.iter().cloned())
                .collect::<std::collections::BTreeSet<_>>()
                .into_iter()
                .map(Filter::Project)
                .collect()
        });
        let mut rows = view();
        for (title, names) in [("Machines", machines), ("Projects", projects)] {
            rows = rows.child(
                text(title)
                    .pt(GROUP)
                    .text_size(SMALL)
                    .font_weight(FontWeight::SEMIBOLD)
                    .text_color(quiet),
            );
            for choice in names {
                let name = choice.clone().label();
                let value = choice.clone();
                let selected = move || filter.with(|f| f.as_ref() == Some(&value));
                rows = rows.child(
                    button()
                        .accessibility_label(name.clone())
                        .selected(selected.clone())
                        .min_h(|| px(48.0).max(BODY * font_scale() + GROUP))
                        .py(PART)
                        .flex_row()
                        .items_center()
                        .gap(SIBLING)
                        .active(|s| s.opacity(0.7))
                        .on_press(move || {
                            filter.set(Some(choice.clone()));
                            showing.set(false);
                        })
                        .child(
                            text(name)
                                .flex_1()
                                .min_w(px(0.0))
                                .text_size(BODY)
                                .text_color(ink),
                        )
                        .child(when(selected, || {
                            icon(Icon::Check, 20.0, || theme().primary)
                        })),
                );
            }
        }
        scroll()
            .max_h(|| window().height * 0.6)
            .child(rows.pb(GROUP))
    })
}

#[cfg(test)]
mod tests {
    use crate::tests::phone;
    use nsh_core::prelude::*;
    use rho_mobile_core::FakeMachine;

    #[test]
    fn search_bar_fits_viewport_at_standard_and_accessibility_xxl() -> Result<(), String> {
        let desk = FakeMachine::start();
        desk.save_session("atlas", "Chart routes");
        let mut app = phone(&desk, None);
        app.set_viewport(Size {
            width: px(393.),
            height: px(852.),
        })?;
        app.wait_for("label:Search")?;
        app.press("label:Search")?;
        app.wait_for("id:search-input")?;
        let input_std = app.screen().layout("id:search-input")?.unwrap().bounds;
        let filter_std = app.screen().layout("label:Filter")?.unwrap().bounds;
        let cancel_std = app.screen().layout("label:Cancel")?.unwrap().bounds;
        assert!(cancel_std.right() <= px(393.));
        assert!(filter_std.right() <= cancel_std.left());
        assert!(input_std.right() <= filter_std.left());

        app.set_environment("xxl", |e| e.font_scale = 2.5)?;
        app.wait_for("id:search-input")?;
        let input_xxl = app.screen().layout("id:search-input")?.unwrap().bounds;
        let filter_xxl = app.screen().layout("label:Filter")?.unwrap().bounds;
        let cancel_xxl = app.screen().layout("label:Cancel")?.unwrap().bounds;
        assert!(
            filter_xxl.top() >= input_xxl.bottom(),
            "Filter ({filter_xxl:?}) should stack below Search ({input_xxl:?}) at XXL"
        );
        assert!(
            cancel_xxl.top() >= input_xxl.bottom(),
            "Cancel ({cancel_xxl:?}) should stack below Search ({input_xxl:?}) at XXL"
        );
        assert!(
            cancel_xxl.right() <= px(393.),
            "Cancel overflows viewport at XXL: {cancel_xxl:?}"
        );
        assert!(
            input_xxl.size.width > px(250.),
            "Search input should use full width at XXL: {input_xxl:?}"
        );
        Ok(())
    }
}
