//! The transcript, as rho-ui's `transcript.rs` and `work.rs` draw it: the
//! person's bubbles, runs of work that fold, and replies as Markdown.

use nsh_base::{TextViewCodeAction, TextViewPart, TextViewParts, button, text_view, theme};
use nsh_core::prelude::*;
use rho_mobile_core::{
    BotChatRow, DeferredOutput, FileDiff, HandoffStage, ImageRef, Lead, ListRow, Messaging, Origin,
    OutputKind, SearchLine, SessionTimeline, SessionWriter, TimelineRow, ToolBody, ToolFact,
    ToolKind, ToolState, ToolStep, TurnState, WorkRow, WorkStep,
};

use crate::{
    design::{
        self, BODY, BODY_LINE, CONTENT_WIDTH, GROUP, ICON_COLUMN, Icon, PART, SIBLING, SMALL,
        SMALL_LINE, XSMALL, icon, ink, link, quiet, thought,
    },
    session::{ChatFooter, Open, chat_footer_state},
};

const FOLLOW: Points = px(40.0);

#[derive(Clone, Default)]
pub(crate) struct Arrivals {
    pub(crate) away: bool,
    pub pending: Vec<u32>,
}

impl Arrivals {
    pub fn changed(&mut self, before: &SessionTimeline, change: &rho_mobile_core::TimelineChange) {
        if self.away {
            return;
        }
        if let Some(from) = change.truncated_entry {
            self.pending.retain(|entry| *entry < from);
            return;
        }
        if let Some(chat) = &change.bot_chat {
            // A post can finish in an existing slot. Only the projection knows
            // which deliveries are live; raw assistant entries can be private notes.
            let Some(old) = &before.bot_chat else { return };
            let arrived = |row: &BotChatRow| match row {
                BotChatRow::Post {
                    entry,
                    arrived: true,
                    ..
                } => Some(*entry),
                _ => None,
            };
            let previous: std::collections::HashSet<_> =
                old.rows.iter().filter_map(arrived).collect();
            let last_person = old.rows.iter().rev().find_map(|row| match row {
                BotChatRow::Person { entry, .. } => Some(*entry),
                _ => None,
            });
            self.pending
                .extend(chat.rows.iter().filter_map(|row| match row {
                    BotChatRow::Person { entry, .. } if Some(*entry) > last_person => Some(*entry),
                    _ => arrived(row).filter(|entry| !previous.contains(entry)),
                }));
        } else {
            let added = before.rows.len().saturating_sub(change.rows_from as usize);
            self.pending.extend(
                change
                    .rows
                    .iter()
                    .skip(added)
                    .filter_map(message)
                    .map(|(entry, _)| entry),
            );
        }
    }
}

fn message(row: &TimelineRow) -> Option<(u32, bool)> {
    match row {
        TimelineRow::User {
            entry,
            origin: None,
            ..
        } => Some((*entry, true)),
        TimelineRow::Agent { entry, .. } => Some((*entry, false)),
        _ => None,
    }
}

#[derive(Clone, PartialEq)]
enum Item {
    Row(TimelineRow, Option<String>),
    Chat(BotChatRow),
    Activity(rho_mobile_core::BotChatActivity),
    Failed(String),
    NotRestored(String),
    Stopped,
}

#[derive(Clone, PartialEq)]
enum CellKind {
    Empty,
    Agent,
    UserBubble,
    BotPost { mentions: String },
    Static(Item),
}

fn footer_item(footer: ChatFooter) -> Item {
    match footer {
        ChatFooter::Activity(a) => Item::Activity(a),
        ChatFooter::Failed(m) => Item::Failed(m),
        ChatFooter::NotRestored(m) => Item::NotRestored(m),
        ChatFooter::Stopped => Item::Stopped,
    }
}

pub(crate) fn transcript(open: Open, handle: ElementRef) -> impl IntoElement {
    provide_context(markdown_parts());
    let owner = Owner::current();
    let live = use_context::<crate::live::Live>();
    let child_showing = signal(false);
    let child_title = signal(String::new());
    let child_open = signal(None::<Open>);
    let child_choices = signal(Vec::<ListRow>::new());
    let child_missing = signal(None::<String>);

    let detach_child = move || {
        if let Some(prev) = child_open.get_untracked() {
            child_open.set(None);
            if let Some(live) = live {
                live.child.set(None);
            }
            owner.run(|| spawn(prev.close()));
        }
    };
    effect(move || {
        if !child_showing.get() {
            detach_child();
        }
    });
    cleanup(move || {
        if let Some(prev) = child_open.try_get().flatten() {
            if let Some(live) = live {
                live.child.try_set(None);
            }
            spawn(prev.close());
        }
    });

    let attach_child = move |row: ListRow| {
        detach_child();
        let next = owner.run(|| Open::new(open.client(), row.machine.clone(), row.id.clone()));
        if let Some(live) = live {
            live.child.set(Some(next));
        }
        child_title.set(row.title);
        child_choices.set(Vec::new());
        child_missing.set(None);
        child_open.set(Some(next));
        child_showing.set(true);
        owner.run(|| spawn(next.attach()));
    };

    let open_child = move |label: String| {
        if let Some(listing) = open.agents()
            && !listing.rows.is_empty()
        {
            let matched = listing
                .rows
                .iter()
                .find(|r| r.title == label || label.contains(&r.title) || r.title.contains(&label))
                .or_else(|| (listing.rows.len() == 1).then(|| &listing.rows[0]));
            if let Some(row) = matched.cloned() {
                attach_child(row);
            } else {
                detach_child();
                child_title.set(label);
                child_missing.set(None);
                child_choices.set(listing.rows);
                child_showing.set(true);
            }
        } else {
            detach_child();
            child_title.set(label.clone());
            child_choices.set(Vec::new());
            child_missing.set(Some(label));
            child_showing.set(true);
        }
    };

    let child_sheet = crate::panel(
        child_showing,
        "Subagent",
        when(
            move || child_showing.get(),
            move || {
                view()
                    .h(move || window().height * 0.55)
                    .child(dynamic(move || {
                        if let Some(child) = child_open.get() {
                            return view()
                                .flex_1()
                                .child(
                                    text(move || child_title.get())
                                        .text_size(SMALL)
                                        .text_color(quiet)
                                        .py(SIBLING)
                                        .number_of_lines(1),
                                )
                                .child(messages(child, element_ref(), false, move |_| {}))
                                .child(status_bar(child))
                                .into_element();
                        }
                        let choices = child_choices.get();
                        if !choices.is_empty() {
                            return scroll()
                                .flex_1()
                                .child(view().gap(SIBLING).py(SIBLING).children(
                                    choices.into_iter().map(move |row| {
                                        let title = row.title.clone();
                                        button()
                                            .accessibility_label(title.clone())
                                            .min_h(px(48.0))
                                            .px(GROUP)
                                            .rounded(GROUP)
                                            .border_1()
                                            .border_color(|| theme().border)
                                            .active(|s| s.opacity(0.65))
                                            .flex_row()
                                            .items_center()
                                            .gap(SIBLING)
                                            .on_press(move || attach_child(row.clone()))
                                            .child(icon(Icon::Sessions, 16.0, quiet))
                                            .child(
                                                text(title)
                                                    .flex_1()
                                                    .text_size(BODY)
                                                    .text_color(ink)
                                                    .number_of_lines(1),
                                            )
                                            .child(icon(Icon::Folded, 16.0, quiet))
                                    }),
                                ))
                                .into_element();
                        }
                        let label = child_missing.get().unwrap_or_default();
                        view()
                            .py(GROUP)
                            .gap(SIBLING)
                            .child(line(Icon::Sessions, label))
                            .child(
                                text("Subagent unavailable")
                                    .text_size(SMALL)
                                    .text_color(quiet),
                            )
                            .into_element()
                    }))
            },
        ),
    );

    view()
        .flex_1()
        .child(messages(open, handle, false, open_child))
        .child(status_bar(open))
        .child(crate::panel(
            open.details,
            "Details",
            when(
                move || open.details.get(),
                move || {
                    view()
                        .h(move || {
                            let count = open.count(true);
                            let cap = window().height * 0.55;
                            if count == 0 {
                                px(48.0)
                            } else {
                                px((count as f32) * 160.0 + 48.0).min(cap)
                            }
                        })
                        .child(messages(open, element_ref(), true, open_child))
                },
            ),
        ))
        .child(child_sheet)
}

fn status_bar(open: Open) -> impl IntoElement {
    let status = computed(move || {
        if open.is_detached() || open.is_not_restored() {
            let label = match open.writer() {
                SessionWriter::Ended { continuable: false } => Some("Session ended".to_owned()),
                _ => None,
            };
            return Some((label, true));
        }
        match open.writer() {
            SessionWriter::Run {
                continuable, kept, ..
            } => {
                let note = if kept {
                    "Its parent is following it up"
                } else if continuable {
                    "Message it once its run ends"
                } else {
                    "Subagent running"
                };
                let summary = open.composing_summary();
                let text = match summary {
                    Some(s) => format!("{s} · {note}"),
                    None => note.to_owned(),
                };
                Some((Some(text), false))
            }
            SessionWriter::Ended { continuable: false } => {
                let summary = open.composing_summary();
                let text = match summary {
                    Some(s) => format!("{s} · Session ended"),
                    None => "Session ended".to_owned(),
                };
                Some((Some(text), false))
            }
            _ => None,
        }
    });
    dynamic(move || {
        let (label, reconnect) = status.get()?;
        Some(
            view()
                .px_4()
                .pt(SIBLING)
                .pb(move || {
                    if open.error.with(|e| !e.is_empty()) {
                        SIBLING
                    } else {
                        safe_area().bottom + SIBLING
                    }
                })
                .border_t_1()
                .border_color(|| theme().border)
                .flex_row()
                .items_center()
                .gap(SIBLING)
                .children(label.map(|msg| {
                    text(msg)
                        .flex_1()
                        .text_size(SMALL)
                        .text_color(quiet)
                        .number_of_lines(2)
                }))
                .children(reconnect.then(|| {
                    button()
                        .test_id("reconnect")
                        .accessibility_label("Reconnect")
                        .min_h(px(44.0))
                        .px(GROUP)
                        .rounded(GROUP)
                        .bg(|| theme().primary)
                        .active(|s| s.opacity(0.8))
                        .justify_center()
                        .items_center()
                        .on_press(move || open.reconnect())
                        .child(
                            text("Reconnect")
                                .text_size(SMALL)
                                .font_weight(FontWeight::MEDIUM)
                                .text_color(|| theme().primary_foreground),
                        )
                })),
        )
    })
}

fn messages(
    open: Open,
    handle: ElementRef,
    details: bool,
    open_child: impl Fn(String) + Copy + 'static,
) -> impl IntoElement {
    let showing = signal(false);
    let steps = signal(Vec::new());
    let count = move || open.count(details);
    let rows = list(count, move |at| {
        let rev = signal(0_u64);
        let row_key = computed(move || open.first_key(details) + at.index() as i64);
        let use_chat = computed(move || !details && open.has_bot_chat());
        let watched = stored(None::<(bool, i64)>);

        let sync_watch = move |chat: bool, key: i64| {
            watched.with(|prev| {
                if *prev != Some((chat, key)) {
                    if let Some((old_chat, old_key)) = *prev {
                        open.unwatch_row(old_chat, old_key, rev);
                    }
                    open.watch_row(chat, key, rev);
                    *prev = Some((chat, key));
                }
            });
        };
        untracked(|| sync_watch(use_chat.get(), row_key.get()));
        effect(move || sync_watch(use_chat.get(), row_key.get()));
        cleanup(move || {
            if let Some(Some((old_chat, old_key))) = watched.try_with(Option::take) {
                open.unwatch_row(old_chat, old_key, rev);
            }
        });

        let kind = computed(move || {
            open.epoch();
            rev.get();
            let key = row_key.get();
            open.with_row(key, details, |t, index| {
                let (Some(t), Some(index)) = (t, index) else {
                    return CellKind::Empty;
                };
                if !details && let Some(chat) = &t.bot_chat {
                    if let Some(row) = chat.rows.get(index) {
                        return match row {
                            BotChatRow::Post { mentions, .. } => CellKind::BotPost {
                                mentions: mentions.clone(),
                            },
                            BotChatRow::Detail {
                                row: TimelineRow::Surface { surface, call, .. },
                            } if !open.surfaces.with(|calls| calls.get(surface) == Some(call)) => {
                                CellKind::Empty
                            }
                            other => CellKind::Static(Item::Chat(other.clone())),
                        };
                    }
                    return chat_footer_state(t, chat)
                        .map(|f| CellKind::Static(footer_item(f)))
                        .unwrap_or(CellKind::Empty);
                }
                if let Some(row) = t.rows.get(index) {
                    return match row {
                        TimelineRow::Agent { .. } => CellKind::Agent,
                        TimelineRow::User {
                            origin: None,
                            images,
                            text,
                            ..
                        } if images.is_empty() && !text.is_empty() => CellKind::UserBubble,
                        TimelineRow::Wake {
                            explained: true, ..
                        } => CellKind::Empty,
                        TimelineRow::Surface { surface, call, .. }
                            if !open.surfaces.with(|calls| calls.get(surface) == Some(call)) =>
                        {
                            CellKind::Empty
                        }
                        other => {
                            CellKind::Static(Item::Row(other.clone(), Open::took_at(t, index)))
                        }
                    };
                }
                match &t.state {
                    TurnState::Failed { message } => {
                        CellKind::Static(Item::Failed(message.clone()))
                    }
                    TurnState::NotRestored { message } => {
                        CellKind::Static(Item::NotRestored(message.clone()))
                    }
                    TurnState::Cancelled => CellKind::Static(Item::Stopped),
                    _ => CellKind::Empty,
                }
            })
        });

        let entry_identity = computed(move || {
            if details {
                return None;
            }
            open.epoch();
            rev.get();
            let key = row_key.get();
            open.with_row(key, false, |t, index| {
                let (Some(t), Some(index)) = (t, index) else {
                    return None;
                };
                if let Some(chat) = &t.bot_chat {
                    return match chat.rows.get(index) {
                        Some(BotChatRow::Person { entry, .. }) => Some((*entry, true)),
                        Some(BotChatRow::Post { entry, .. }) => Some((*entry, false)),
                        _ => None,
                    };
                }
                t.rows.get(index).and_then(message)
            })
        });

        // Only trigger an entrance rebuild when an entry is actually pending arrival,
        // so scrolling through history never tears down recycled cells.
        let entrance = computed(move || {
            let replay = open.replay.get();
            let (entry, sent) = entry_identity.get()?;
            let has_pending = open.arrivals.with_untracked(|a| a.pending.contains(&entry));
            if !has_pending {
                return None;
            }
            let mut claimed = false;
            open.arrivals.update(|a| {
                if let Some(pos) = a.pending.iter().position(|id| *id == entry) {
                    a.pending.swap_remove(pos);
                    claimed = true;
                }
            });
            claimed.then_some((replay, entry, sent))
        });

        let agent_markdown = move || {
            open.epoch();
            rev.get();
            let key = row_key.get();
            open.with_row(key, details, |t, index| {
                let (Some(t), Some(index)) = (t, index) else {
                    return SharedString::default();
                };
                match t.rows.get(index) {
                    Some(TimelineRow::Agent { text, .. }) => SharedString::from(text.clone()),
                    _ => SharedString::default(),
                }
            })
        };

        let user_markdown = move || {
            open.epoch();
            rev.get();
            let key = row_key.get();
            open.with_row(key, details, |t, index| {
                let (Some(t), Some(index)) = (t, index) else {
                    return SharedString::default();
                };
                match t.rows.get(index) {
                    Some(TimelineRow::User { text, .. }) => SharedString::from(text.clone()),
                    _ => SharedString::default(),
                }
            })
        };

        let post_markdown = move || {
            open.epoch();
            rev.get();
            let key = row_key.get();
            open.with_row(key, false, |t, index| {
                let (Some(t), Some(index)) = (t, index) else {
                    return SharedString::default();
                };
                match t.bot_chat.as_ref().and_then(|c| c.rows.get(index)) {
                    Some(BotChatRow::Post { text, .. }) => SharedString::from(text.clone()),
                    _ => SharedString::default(),
                }
            })
        };

        let is_streaming = move || open.is_streaming_key(row_key.get(), details);

        dynamic(move || {
            let mut cell = view().px_4().items_center();
            if let Some((_, _, sent)) = entrance.get()
                && !reduce_motion()
            {
                let spec = MotionSpec::new(KeyframeTiming::new(design::SWAP_MS));
                let spec = if sent {
                    spec.values(MotionChannel::TranslateY, [design::SEND_RISE, 0.0])
                        .spring(design::SETTLE)
                } else {
                    spec.values(MotionChannel::TranslateY, [design::REPLY_RISE, 0.0])
                        .values(MotionChannel::Opacity, [0.0, 1.0])
                };
                cell = cell.bind_motion(&motion().entering(spec));
            }
            cell.child(dynamic(move || {
                let body: AnyElement = match kind.get() {
                    CellKind::Empty => return None,
                    CellKind::Agent => reply_live(agent_markdown, is_streaming).into_element(),
                    CellKind::UserBubble => bubble_live(user_markdown).into_element(),
                    CellKind::BotPost { mentions } => view()
                        .gap(SIBLING)
                        .child(dynamic(move || match open.messaging.get() {
                            Messaging::Channel(Some(name)) => Some(line(Icon::Send, name)),
                            _ => None,
                        }))
                        .children((!mentions.is_empty()).then(|| line(Icon::Send, mentions)))
                        .child(reply_live(post_markdown, is_streaming))
                        .into_element(),
                    CellKind::Static(item) => match item {
                        Item::Chat(row) => {
                            crate::bot_chat::draw(row, open, showing, steps, open_child)?
                        }
                        Item::Activity(activity) => crate::bot_chat::activity(activity),
                        Item::Row(row, took) => draw(row, took, showing, steps, open_child),
                        Item::Failed(message) => {
                            line(Icon::Failed, format!("Failed · {message}")).into_element()
                        }
                        Item::NotRestored(message) => {
                            error_line(Icon::Failed, message).into_element()
                        }
                        Item::Stopped => line(Icon::Stopped, "Stopped".into()).into_element(),
                    },
                };
                Some(view().w_full().max_w(CONTENT_WIDTH).pb(GROUP).child(body))
            }))
        })
    })
    .element_ref(&handle)
    .key_at(move |i| open.first_key(details) + i as i64)
    .on_load_more_at_start(move || open.earlier())
    .initial_scroll_at_end()
    .follow_end(FOLLOW)
    .on_scroll(move |e: &ScrollEvent| {
        if details {
            return;
        }
        open.arrivals.update(|a| {
            a.away = e.content_size.height - e.offset.y - e.size.height > FOLLOW;
            if a.away {
                a.pending.clear();
            }
        })
    })
    .keyboard_dismiss_mode(KeyboardDismissMode::Interactive)
    .estimated_item_size(px(120.0))
    .content_padding_top(px(16.0))
    .content_padding_bottom(move || {
        let has_bottom_bar = open.writable()
            || open.is_detached()
            || open.is_not_restored()
            || matches!(
                open.writer(),
                SessionWriter::Run { .. } | SessionWriter::Ended { continuable: false }
            );
        if details || has_bottom_bar {
            px(0.0)
        } else {
            safe_area().bottom + SIBLING
        }
    })
    .test_id(if details {
        "chat-transcript"
    } else {
        "transcript"
    })
    .flex_1();
    let work_sheet = when(
        move || showing.get(),
        move || {
            scroll()
                .min_h(px(0.0))
                .max_h(move || window().height * 0.65)
                .child(dynamic(move || {
                    steps.with(|items| view().children(items.iter().map(step)))
                }))
        },
    );
    view()
        .flex_1()
        .child(rows)
        .child(crate::panel(showing, "Work", work_sheet))
}

pub(crate) fn draw(
    row: TimelineRow,
    took: Option<String>,
    showing: Signal<bool>,
    steps: Signal<Vec<WorkStep>>,
    open_child: impl Fn(String) + Copy + 'static,
) -> AnyElement {
    match row {
        TimelineRow::User {
            text,
            images,
            origin,
            ..
        } => {
            let mut message = view().gap(SIBLING);
            if let Some(origin) = origin {
                let name = match origin {
                    Origin::Session { title, .. } => {
                        title.unwrap_or_else(|| "Another session".into())
                    }
                    Origin::Discord(asked) => asked.name,
                    Origin::Rho(_) => "Rho".into(),
                    Origin::Other => "Message".into(),
                };
                message = message.child(line(Icon::Send, name)).child(reply(text));
            } else if !text.is_empty() {
                message = message.child(bubble(text));
            }
            for image in images {
                let name = match image {
                    ImageRef::Held { index, .. } => format!("Image {}", index + 1),
                    ImageRef::File { src, .. } => src,
                    ImageRef::Surface { surface, .. } => surface,
                };
                message = message.child(line(Icon::Read, name));
            }
            message.into_element()
        }
        TimelineRow::Agent { text, .. } => reply(text).into_element(),
        TimelineRow::Work(work) => run(work, took, showing, steps).into_element(),
        TimelineRow::Notice { lines, detail, .. } => {
            let title = view().children(
                lines
                    .into_iter()
                    .map(|notice| line(Icon::Mark, notice.text)),
            );
            if let Some(detail) = detail {
                let expanded = signal(false);
                view()
                    .gap(SIBLING)
                    .child(
                        button()
                            .test_id("notice")
                            .min_h(px(44.0))
                            .active(|s| s.opacity(0.65))
                            .flex_row()
                            .items_center()
                            .on_press(move || expanded.update(|v| *v = !*v))
                            .child(title.flex_1())
                            .child(
                                when(expanded, || icon(Icon::Open, 16.0, quiet))
                                    .otherwise(|| icon(Icon::Folded, 16.0, quiet)),
                            ),
                    )
                    .child(when(expanded, move || reply(detail.clone())))
                    .into_element()
            } else {
                title.into_element()
            }
        }
        TimelineRow::Compaction { before, after, .. } => line(
            Icon::Think,
            format!("Compacted · {before} to {after} messages"),
        )
        .into_element(),
        TimelineRow::Handoff(row) => {
            let name = row.to.name;
            let (glyph, label) = match row.stage {
                HandoffStage::Running => (Icon::Think, format!("Handing off to {name}")),
                HandoffStage::Done { .. } => (Icon::Other, format!("Handed off to {name}")),
                HandoffStage::Failed { reason, .. } => {
                    (Icon::Failed, format!("Handoff failed · {reason}"))
                }
            };
            line(glyph, label).into_element()
        }
        TimelineRow::Child { label, .. } => {
            let tap_label = label.clone();
            button()
                .test_id("child-card")
                .accessibility_label(label.clone())
                .active(|s| s.opacity(0.65))
                .min_h(px(48.0))
                .rounded(GROUP)
                .p(GROUP)
                .border_1()
                .border_color(|| theme().border)
                .flex_row()
                .items_center()
                .gap(SIBLING)
                .on_press(move || {
                    dismiss_keyboard();
                    open_child(tap_label.clone());
                })
                .child(view().flex_1().child(line(Icon::Sessions, label)))
                .child(icon(Icon::Folded, 16.0, quiet))
                .into_element()
        }
        TimelineRow::Wake { returned, .. } => line(
            Icon::Other,
            match returned {
                0 => "Rho continued on its own".into(),
                1 => "An agent returned".into(),
                n => format!("{n} agents returned"),
            },
        )
        .into_element(),
        TimelineRow::Surface { surface, .. } => {
            line(Icon::Other, format!("UI · {surface}")).into_element()
        }
    }
}

pub(crate) fn line(glyph: Icon, label: String) -> impl IntoElement {
    view()
        .flex_row()
        .items_center()
        .gap(SIBLING)
        .child(icon(glyph, 16.0, quiet))
        .child(text(label).flex_1().text_size(SMALL).text_color(quiet))
}

fn error_line(glyph: Icon, label: String) -> impl IntoElement {
    view()
        .flex_row()
        .items_center()
        .gap(SIBLING)
        .child(icon(glyph, 16.0, || theme().destructive))
        .child(
            text(label)
                .flex_1()
                .text_size(SMALL)
                .text_color(|| theme().destructive),
        )
}

fn bubble(markdown: String) -> impl IntoElement {
    bubble_live(move || SharedString::from(markdown.clone()))
}

fn bubble_live(markdown: impl Fn() -> SharedString + 'static) -> impl IntoElement {
    view().flex_row().justify_end().child(
        view()
            .max_w(relative(0.86))
            .px(GROUP)
            .py(SIBLING)
            .rounded(px(12.0))
            .bg(move || theme().muted)
            .child(
                text_view()
                    .markdown(move || Some(markdown()))
                    .options(nsh_base::MarkdownOptions {
                        preserve_line_breaks: true,
                        ..Default::default()
                    })
                    .selectable(true)
                    .text_size(BODY)
                    .line_height(SMALL_LINE)
                    .text_color(ink),
            ),
    )
}

pub(crate) fn reply(markdown: String) -> impl IntoElement {
    text_view()
        .markdown(markdown)
        .selectable(true)
        .code_block_actions(vec![
            TextViewCodeAction::new("copy").with_label("Copy code"),
        ])
        .gap(px(16.0))
        .text_size(BODY)
        .line_height(BODY_LINE)
        .text_color(ink)
}

fn reply_live(
    markdown: impl Fn() -> SharedString + 'static,
    streaming: impl Fn() -> bool + 'static,
) -> impl IntoElement {
    text_view()
        .markdown(move || Some(markdown()))
        .options(move || nsh_base::MarkdownOptions {
            streaming: streaming(),
            ..Default::default()
        })
        .selectable(true)
        .code_block_actions(vec![
            TextViewCodeAction::new("copy").with_label("Copy code"),
        ])
        .gap(px(16.0))
        .text_size(BODY)
        .line_height(BODY_LINE)
        .text_color(ink)
}

fn run(
    work: WorkRow,
    took: Option<String>,
    showing: Signal<bool>,
    steps: Signal<Vec<WorkStep>>,
) -> impl IntoElement {
    let count = work.steps.len();
    let mut label = if count == 1 {
        work.summary.text
    } else {
        format!("{count} steps")
    };
    if let Some(took) = took {
        label.push_str(&format!(" · {took}"));
    }
    let failed = work
        .steps
        .iter()
        .filter(|step| matches!(step, WorkStep::Tool(tool) if tool.status == ToolState::Failed))
        .count();
    button()
        .test_id("work-summary")
        .active(|s| s.opacity(0.6))
        .flex_row()
        .items_center()
        .gap(SIBLING)
        .min_h(px(48.0))
        .on_press(move || {
            dismiss_keyboard();
            steps.set(work.steps.clone());
            showing.set(true);
        })
        .child(icon(Icon::Execute, 18.0, quiet))
        .child(text(label).text_size(BODY).text_color(quiet).flex_1())
        .child(when(failed > 0, move || {
            text(format!("{failed} failed"))
                .text_color(design::removed)
                .text_size(SMALL)
        }))
        .child(icon(Icon::Folded, 18.0, quiet))
}

#[derive(Clone)]
enum StepContent {
    Thought(String),
    Tool {
        title: Option<String>,
        notes: Vec<(bool, String)>,
        body: ToolBody,
        diffs: Vec<FileDiff>,
        deferred: Vec<DeferredOutput>,
    },
}

impl StepContent {
    fn is_empty(&self) -> bool {
        match self {
            Self::Thought(text) => text.is_empty(),
            Self::Tool {
                title,
                notes,
                body,
                diffs,
                deferred,
            } => {
                let body_empty = match body {
                    ToolBody::None => true,
                    ToolBody::Text { text }
                    | ToolBody::Code { text, .. }
                    | ToolBody::Markdown { text } => text.is_empty(),
                    ToolBody::Search { lines } => lines.is_empty(),
                };
                title.is_none()
                    && notes.is_empty()
                    && body_empty
                    && diffs.is_empty()
                    && deferred.is_empty()
            }
        }
    }
}

fn step(step: &WorkStep) -> AnyElement {
    let expanded = signal(false);
    let (mark, color, label, content, facts) = match step {
        WorkStep::Thought { line, text, .. } => (
            Icon::Think,
            thought as fn() -> AdaptiveColor,
            line,
            StepContent::Thought(text.clone()),
            &[][..],
        ),
        WorkStep::Tool(tool) => {
            let (mark, color) = tool_icon(tool);
            let notes = tool
                .facts
                .iter()
                .filter_map(|fact| match fact {
                    ToolFact::Error(note) => Some((true, note.clone())),
                    ToolFact::Note(note) => Some((false, note.clone())),
                    ToolFact::Changed { .. } | ToolFact::Stat(_) => None,
                })
                .collect();
            (
                mark,
                color,
                &tool.line,
                StepContent::Tool {
                    title: tool.title.clone(),
                    notes,
                    body: tool.body.clone(),
                    diffs: tool.diffs.clone(),
                    deferred: tool.deferred.clone(),
                },
                tool.facts.as_slice(),
            )
        }
    };
    let empty = content.is_empty();
    let line = view()
        .flex_row()
        .items_center()
        .gap(PART)
        .min_h(px(48.0))
        .child(column(mark, color))
        .child(
            text(label.clone())
                .number_of_lines(if empty { 0 } else { 1 })
                .text_size(SMALL)
                .text_color(ink)
                .flex_1(),
        )
        .children(facts.iter().filter_map(fact));
    if empty {
        return line.into_element();
    }
    view()
        .child(
            button()
                .expanded(move || Some(expanded.get()))
                .accessibility_label(label.clone())
                .on_press(move || expanded.update(|shown| *shown = !*shown))
                .child(
                    line.child(
                        when(expanded, || icon(Icon::Open, 18.0, quiet))
                            .otherwise(|| icon(Icon::Folded, 18.0, quiet)),
                    ),
                ),
        )
        .child(when(expanded, move || render_step_content(&content)))
        .into_element()
}

fn render_step_content(content: &StepContent) -> AnyElement {
    let mut box_view = view()
        .ml(ICON_COLUMN)
        .p(SIBLING)
        .gap(SIBLING)
        .rounded(px(8.0))
        .bg(move || theme().secondary);
    match content {
        StepContent::Thought(text) => {
            box_view = box_view.child(reply(text.clone()));
        }
        StepContent::Tool {
            title,
            notes,
            body,
            diffs,
            deferred,
        } => {
            if let Some(title) = title {
                box_view = box_view.child(
                    text(title.clone())
                        .font_family("monospace")
                        .text_size(SMALL)
                        .text_color(ink)
                        .select_text(),
                );
            }
            for (is_error, note) in notes {
                let is_error = *is_error;
                box_view = box_view.child(
                    text(note.clone())
                        .text_size(SMALL)
                        .text_color(move || {
                            if is_error {
                                theme().destructive
                            } else {
                                quiet()
                            }
                        })
                        .select_text(),
                );
            }
            match body {
                ToolBody::None => {}
                ToolBody::Text { text: body_text }
                | ToolBody::Code {
                    text: body_text, ..
                } => {
                    if !body_text.is_empty() {
                        box_view = box_view.child(
                            text(body_text.clone())
                                .font_family("monospace")
                                .text_size(SMALL)
                                .text_color(ink)
                                .select_text(),
                        );
                    }
                }
                ToolBody::Markdown { text: md } => {
                    if !md.is_empty() {
                        box_view = box_view.child(reply(md.clone()));
                    }
                }
                ToolBody::Search { lines } => {
                    if !lines.is_empty() {
                        box_view = box_view.child(render_search_lines(lines));
                    }
                }
            }
            for diff in diffs {
                box_view = box_view.child(render_diff(diff));
            }
            for item in deferred {
                let kind = match item.kind {
                    OutputKind::Text => "Output",
                    OutputKind::Image => "Image",
                    OutputKind::Diff => "Diff",
                };
                box_view =
                    box_view.child(line(Icon::Other, format!("{kind} · {} bytes", item.bytes)));
            }
        }
    }
    box_view.into_element()
}

fn render_search_lines(lines: &[SearchLine]) -> impl IntoElement {
    let mut rows = view().gap(PART);
    for entry in lines {
        match entry {
            SearchLine::File { path } => {
                rows = rows.child(
                    text(path.clone())
                        .text_size(SMALL)
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(ink),
                );
            }
            SearchLine::Hit {
                line: line_no,
                text: content,
                ..
            } => {
                rows = rows.child(
                    view()
                        .flex_row()
                        .gap(SIBLING)
                        .child(
                            text(line_no.to_string())
                                .font_family("monospace")
                                .text_size(XSMALL)
                                .text_color(quiet)
                                .flex_shrink_0(),
                        )
                        .child(
                            text(content.clone())
                                .font_family("monospace")
                                .text_size(XSMALL)
                                .text_color(ink)
                                .flex_1()
                                .select_text(),
                        ),
                );
            }
            SearchLine::Note { text: note } => {
                rows = rows.child(text(note.clone()).text_size(XSMALL).text_color(quiet));
            }
        }
    }
    rows
}

fn render_diff(diff: &FileDiff) -> impl IntoElement {
    let mut patch_lines = view();
    for raw in diff.patch.lines() {
        let owned = raw.to_owned();
        if raw.starts_with('+') && !raw.starts_with("+++") {
            patch_lines = patch_lines.child(
                view().px(PART).bg(|| design::added().opacity(0.12)).child(
                    text(owned)
                        .font_family("monospace")
                        .text_size(XSMALL)
                        .text_color(design::added)
                        .select_text(),
                ),
            );
        } else if raw.starts_with('-') && !raw.starts_with("---") {
            patch_lines = patch_lines.child(
                view()
                    .px(PART)
                    .bg(|| design::removed().opacity(0.12))
                    .child(
                        text(owned)
                            .font_family("monospace")
                            .text_size(XSMALL)
                            .text_color(design::removed)
                            .select_text(),
                    ),
            );
        } else if raw.starts_with("@@") {
            patch_lines = patch_lines.child(
                view().px(PART).child(
                    text(owned)
                        .font_family("monospace")
                        .text_size(XSMALL)
                        .text_color(quiet),
                ),
            );
        } else {
            patch_lines = patch_lines.child(
                view().px(PART).child(
                    text(owned)
                        .font_family("monospace")
                        .text_size(XSMALL)
                        .text_color(ink)
                        .select_text(),
                ),
            );
        }
    }
    view()
        .gap(PART)
        .child(
            text(diff.path.clone())
                .text_size(XSMALL)
                .font_weight(FontWeight::SEMIBOLD)
                .text_color(quiet),
        )
        .child(scroll().horizontal().child(patch_lines))
}

fn column(which: Icon, color: fn() -> AdaptiveColor) -> impl IntoElement {
    view()
        .w(ICON_COLUMN)
        .items_center()
        .flex_shrink_0()
        .child(icon(which, 14.0, color))
}

/// A tool's kind, or how it ended if not well.
fn tool_icon(tool: &ToolStep) -> (Icon, fn() -> AdaptiveColor) {
    match tool.status {
        ToolState::Failed => return (Icon::Failed, || theme().destructive),
        ToolState::Cancelled => return (Icon::Stopped, quiet),
        ToolState::Pending | ToolState::Running | ToolState::Done => {}
    }
    let which = match tool.lead {
        Lead::Sessions => Icon::Sessions,
        Lead::Tool(kind) => match kind {
            ToolKind::Read => Icon::Read,
            ToolKind::Edit => Icon::Edit,
            ToolKind::Search => Icon::Search,
            ToolKind::Execute => Icon::Execute,
            ToolKind::Think => Icon::Think,
            ToolKind::Fetch => Icon::Fetch,
            ToolKind::Other => Icon::Other,
        },
    };
    (which, quiet)
}

/// What a step's line says of `fact`; its notes and errors open under it.
fn fact(fact: &ToolFact) -> Option<AnyElement> {
    let small = |label: String| {
        text(label)
            .font_family("monospace")
            .text_size(XSMALL)
            .flex_shrink_0()
    };
    match fact {
        ToolFact::Changed { added, removed } => Some(
            view()
                .flex_row()
                .gap(PART)
                .flex_shrink_0()
                .child(small(format!("+{added}")).text_color(design::added))
                .child(small(format!("−{removed}")).text_color(design::removed))
                .into_element(),
        ),
        ToolFact::Stat(stat) => Some(small(stat.clone()).text_color(quiet).into_element()),
        ToolFact::Note(_) | ToolFact::Error(_) => None,
    }
}

/// How Markdown's parts look, after rho-ui's `message_style`.
fn markdown_parts() -> TextViewParts {
    TextViewParts::new()
        .part(TextViewPart::Strong, |s| s.font_weight(FontWeight::BOLD))
        .part(TextViewPart::Code, |s| {
            s.bg(theme().accent).rounded(px(4.0))
        })
        .part(TextViewPart::Link, |s| s.text_color(link()))
        .part(TextViewPart::CodeBlock, |s| {
            s.bg(theme().muted).border(px(0.0)).rounded(px(6.0))
        })
        .part(TextViewPart::CodeBlockCode, |s| {
            s.px(px(18.0))
                .pt(px(26.0))
                .pb(px(21.0))
                .text_size(px(13.0))
                .line_height(px(22.0))
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::Open;
    use nsh_core::{MountItem, animation::AnimationOp};
    use nsh_engine::{EngineConfig, Root};
    use nsh_testing::Headless;
    use rho_mobile_core::{
        BotChat, Client, ClientEvent, Composing, Resume, SessionWriter, TimelineChange,
    };
    use std::sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    };

    #[component]
    fn Messages() -> impl IntoElement {
        message_fixture(false)
    }

    #[component]
    fn BotMessages() -> impl IntoElement {
        message_fixture(true)
    }

    fn message_fixture(bot: bool) -> impl IntoElement {
        let open = Open::new(
            signal_with(Arc::new(Client::new()), SignalEquals::Never),
            "desk".into(),
            "work".into(),
        );
        let reply = |entry, text: &str| TimelineRow::Agent {
            entry,
            text: text.into(),
        };
        let post = |entry, text: &str, arrived| BotChatRow::Post {
            entry,
            text: text.into(),
            mentions: String::new(),
            arrived,
        };
        let chat = move |sent, delivered| {
            bot.then(|| {
                let mut rows = vec![post(1, "Earlier post", false)];
                if sent {
                    rows.push(BotChatRow::Person {
                        entry: 80,
                        text: "Question".into(),
                        images: vec![],
                        reaction: None,
                    });
                }
                if delivered {
                    rows.push(post(82, "Answer", true));
                }
                BotChat {
                    rows,
                    activity: None,
                }
            })
        };
        let history = move || {
            open.apply(ClientEvent::TimelineReplaced {
                machine: "desk".into(),
                session: "work".into(),
                resume: Resume::Reset,
                timeline: SessionTimeline {
                    rows: (0..80).map(|i| reply(i, "Earlier")).collect(),
                    turns: vec![],
                    state: TurnState::Idle,
                    earlier: None,
                    bot_chat: chat(false, false),
                    inputs: vec![],
                    composing: Composing {
                        queued: None,
                        writer: SessionWriter::Person,
                        agent: None,
                        model: None,
                        reasoning: None,
                        context: None,
                    },
                },
            })
        };
        history();
        let change = move |rows_from, row, bot_chat| {
            open.apply(ClientEvent::TimelineChanged {
                machine: "desk".into(),
                session: "work".into(),
                change: TimelineChange {
                    rows_from,
                    rows: vec![row],
                    truncated_entry: None,
                    turns_from: 0,
                    turns: vec![],
                    bot_chat,
                },
            })
        };
        let mounted = signal(true);
        view()
            .flex_1()
            .child(when(mounted, move || transcript(open, element_ref())))
            .child(
                button()
                    .test_id("toggle")
                    .on_press(move || mounted.update(|m| *m = !*m))
                    .child(text("Toggle")),
            )
            .child(
                button()
                    .test_id("reset")
                    .on_press(history)
                    .child(text("Reset")),
            )
            .child(
                button()
                    .test_id("sent")
                    .on_press(move || {
                        change(
                            80,
                            TimelineRow::User {
                                entry: 80,
                                text: "Question".into(),
                                images: vec![],
                                origin: None,
                            },
                            chat(true, false),
                        )
                    })
                    .child(text("Send")),
            )
            .child(
                button()
                    .test_id("reply")
                    .on_press(move || change(81, reply(81, "Start"), chat(true, false)))
                    .child(text("Reply")),
            )
            .child(
                button()
                    .test_id("chunk")
                    .on_press(move || change(81, reply(81, "Start here"), chat(true, true)))
                    .child(text("Chunk")),
            )
            .child(
                button()
                    .test_id("post")
                    .on_press(move || change(81, reply(81, "Note to self"), chat(true, true)))
                    .child(text("Post")),
            )
    }

    fn entrances(app: &mut Headless) -> impl Fn() -> usize + use<> {
        let starts = Arc::new(AtomicUsize::new(0));
        let seen = starts.clone();
        app.observe(move |_, batch| {
            for item in &batch.items {
                if matches!(
                    item,
                    MountItem::Animation(AnimationOp::StartComposite { .. })
                ) {
                    seen.fetch_add(1, Ordering::Relaxed);
                }
            }
        });
        move || starts.load(Ordering::Relaxed)
    }

    #[test]
    fn only_live_chat_messages_enter_not_notes_or_replay() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<BotMessages>())).unwrap();
        let count = entrances(&mut app);
        app.wait_for("text:Earlier post")?;
        assert_eq!(count(), 0);
        app.press("id:sent")?;
        app.wait_for("text:Question")?;
        assert_eq!(count(), 1);
        app.press("id:reply")?;
        assert!(!app.screen().matches("text:Start")?);
        assert_eq!(count(), 1);
        app.press("id:post")?;
        app.wait_for("text:Answer")?;
        assert_eq!(count(), 2);
        app.press("id:toggle")?;
        assert!(!app.screen().matches("text:Answer")?);
        app.press("id:chunk")?;
        app.press("id:toggle")?;
        app.wait_for("text:Answer")?;
        assert_eq!(count(), 2);
        app.press("id:reset")?;
        app.wait_for("text:Earlier post")?;
        assert_eq!(count(), 2);
        Ok(())
    }

    #[test]
    fn focusing_the_composer_does_not_animate_message_layout() -> Result<(), String> {
        use nsh_core::{EventKind, EventPayload};
        let desk = rho_mobile_core::FakeMachine::start();
        desk.save_session("trails", "Plot a route");
        let mut app = crate::tests::phone(&desk, None);
        app.wait_for("label:Plot a route")?;
        app.press("label:Plot a route")?;
        app.wait_for("text:Small · Medium")?;
        let editor = app.screen().id("id:composer")?;
        let list = app.screen().id("id:transcript")?;
        let animated = Arc::new(std::sync::Mutex::new(std::collections::HashSet::new()));
        let frames = animated.clone();
        app.observe(move |_, batch| {
            let mut animating = false;
            for item in &batch.items {
                match item {
                    MountItem::LayoutAnimation(layout) => animating = layout.update.is_some(),
                    MountItem::Frame { id, .. } if animating => {
                        frames.lock().unwrap().insert(*id);
                    }
                    _ => (),
                }
            }
        });
        app.type_text("id:composer", "cards")?;
        app.wait_for("id:settings-label")?;
        app.press("id:send")?;
        app.engine()
            .control()
            .dispatch_event(editor, EventKind::Blur, EventPayload::None);
        app.wait_for("text:/One test fails/")?;
        assert_eq!(desk.prompts("trails"), 1);
        let animated = animated.lock().unwrap();
        assert!(animated.contains(&editor));
        let mut transcript = std::collections::HashSet::from([list]);
        for node in app.screen().layout_nodes() {
            if transcript.contains(&node.parent) {
                assert!(
                    !animated.contains(&node.id),
                    "animated transcript node {node:?}"
                );
                transcript.insert(node.id);
            }
        }
        assert!(transcript.len() > 1);
        Ok(())
    }

    #[test]
    fn only_live_messages_at_the_end_enter_once() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<Messages>())).unwrap();
        let count = entrances(&mut app);
        app.wait_for("id:sent")?;
        assert_eq!(count(), 0);
        app.press("id:sent")?;
        app.wait_for("text:Question")?;
        assert_eq!(count(), 1);
        app.press("id:reply")?;
        app.wait_for("text:Start")?;
        assert_eq!(count(), 2);
        app.press("id:chunk")?;
        app.wait_for("text:Start here")?;
        app.scroll("id:transcript", px(-10000.))?;
        app.scroll("id:transcript", px(10000.))?;
        app.press("id:reset")?;
        app.scroll("id:transcript", px(-10000.))?;
        app.press("id:sent")?;
        app.scroll("id:transcript", px(10000.))?;
        app.wait_for("text:Question")?;
        assert_eq!(count(), 2);
        app.set_environment("reduce motion", |env| env.reduce_motion = true)?;
        app.press("id:reply")?;
        app.wait_for("text:Start")?;
        assert_eq!(count(), 2);
        Ok(())
    }

    #[component]
    fn TranscriptFeatures() -> impl IntoElement {
        let open = Open::new(
            signal_with(Arc::new(Client::new()), SignalEquals::Never),
            "desk".into(),
            "demo".into(),
        );
        open.load_timeline(SessionTimeline {
            rows: vec![
                TimelineRow::Work(WorkRow {
                    entry: 0,
                    summary: rho_mobile_core::Summary {
                        text: "Searched and edited".into(),
                        lead: Some(Lead::Tool(ToolKind::Search)),
                    },
                    worst_ending: None,
                    steps: vec![
                        WorkStep::Tool(ToolStep {
                            entry: 1,
                            line: "rg".into(),
                            title: Some("rg needle".into()),
                            lead: Lead::Tool(ToolKind::Search),
                            status: ToolState::Done,
                            facts: vec![ToolFact::Note("3 matches".into())],
                            body: ToolBody::Search {
                                lines: vec![
                                    SearchLine::File {
                                        path: "src/lib.rs".into(),
                                    },
                                    SearchLine::Hit {
                                        line: 42,
                                        text: "fn needle() {}".into(),
                                        matches: vec![],
                                    },
                                    SearchLine::Note {
                                        text: "truncated".into(),
                                    },
                                ],
                            },
                            diffs: vec![FileDiff {
                                path: "src/lib.rs".into(),
                                patch: "@@ -1,1 +1,2 @@\n-old line\n+new line".into(),
                            }],
                            images: vec![],
                            deferred: vec![],
                            has_details: true,
                        }),
                        WorkStep::Tool(ToolStep {
                            entry: 2,
                            line: "doc".into(),
                            title: Some("README".into()),
                            lead: Lead::Tool(ToolKind::Read),
                            status: ToolState::Done,
                            facts: vec![],
                            body: ToolBody::Markdown {
                                text: "**Rendered markdown**".into(),
                            },
                            diffs: vec![],
                            images: vec![],
                            deferred: vec![],
                            has_details: true,
                        }),
                    ],
                }),
                TimelineRow::Child {
                    entry: 3,
                    label: "Explore workspace".into(),
                },
            ],
            bot_chat: None,
            turns: vec![],
            state: TurnState::NotRestored {
                message: "session closed: lost".into(),
            },
            earlier: None,
            inputs: vec![],
            composing: rho_mobile_core::Composing {
                queued: None,
                writer: SessionWriter::Ended { continuable: false },
                agent: None,
                model: None,
                reasoning: None,
                context: None,
            },
        });
        view()
            .flex_1()
            .child(super::transcript(open, element_ref()))
    }

    #[test]
    fn not_restored_work_search_diffs_and_subagent_card_work() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<TranscriptFeatures>())).unwrap();
        app.wait_for("text:session closed: lost")?;
        app.wait_for("id:reconnect")?;
        app.wait_for("id:child-card")?;
        app.press("id:work-summary")?;
        app.wait_for("text:rg")?;
        app.press("label:rg")?;
        app.wait_for("text:src/lib.rs")?;
        app.wait_for("text:fn needle() {}")?;
        app.wait_for("text:+new line")?;
        app.press("label:doc")?;
        app.wait_for("text:Rendered markdown")?;
        app.press("id:done")?;
        app.press("id:child-card")?;
        app.wait_for("text:Subagent unavailable")?;
        Ok(())
    }

    #[test]
    fn streaming_chunk_updates_text_without_creating_new_cell() -> Result<(), String> {
        let mut app = Headless::start(EngineConfig::new(Root::of::<Messages>())).unwrap();
        app.wait_for("id:sent")?;
        app.press("id:sent")?;
        app.wait_for("text:Question")?;
        app.press("id:reply")?;
        app.wait_for("text:Start")?;
        let deleted = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let counter = deleted.clone();
        app.observe(move |_, batch| {
            for item in &batch.items {
                if matches!(item, MountItem::Delete { .. }) {
                    counter.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                }
            }
        });
        app.press("id:chunk")?;
        app.wait_for("text:Start here")?;
        assert_eq!(
            deleted.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "streaming chunk tore down existing nodes instead of updating in place"
        );
        Ok(())
    }
}
