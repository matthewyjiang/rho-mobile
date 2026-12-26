import RhoMobileCore
import SwiftUI

/// A bot chat's rows: the person's bubbles, Discord messages, and the
/// outline bubbles the bot sent. Details the plain chat hides are already
/// left out of `chat`.
struct BotChatTranscript: View {
    let chat: BotChat
    let session: SessionKey
    @Binding var folds: Folds
    let marker: TranscriptMarker
    @ScaledLayout private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Posts that have already risen in, so a redraw does not play it again.
    @State private var arrived: Set<UInt32> = []

    var body: some View {
        VStack(alignment: .leading, spacing: layout[Space.group]) {
            ForEach(Array(chat.rows.enumerated()), id: \.offset) { _, row in
                rowView(row).background { marker.at(.row(row.entry)) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func rowView(_ row: BotChatRow) -> some View {
        switch row {
        case let .person(entry, text, images, reaction):
            PersonBubble(entry: entry, text: text, images: images, reaction: reaction)
        case let .discord(entry, messages, folded, olderLeftOut, approval, reaction):
            DiscordMessages(
                entry: entry, messages: messages, folded: folded, olderLeftOut: olderLeftOut,
                approval: approval, reaction: reaction, open: $folds[.message(entry)]
            )
        case let .post(entry, text, mentions, arrivedNow):
            IncomingBubble(entry: entry, text: text, mentions: mentions, reaction: nil)
                .modifier(Arrival(play: arrivedNow && !arrived.contains(entry) && !reduceMotion))
                .onAppear { if arrivedNow { arrived.insert(entry) } }
        case let .unsent(entry, text):
            IncomingBubble(entry: entry, text: text, mentions: "", reaction: nil)
        case let .detail(row):
            detail(row)
        case let .ending(_, text, failed):
            Text(text)
                .font(.subheadline)
                .foregroundStyle(failed ? Color.rhoDanger : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("bot-ending")
        }
    }

    @ViewBuilder private func detail(_ row: TimelineRow) -> some View {
        switch row {
        case let .notice(entry, lines, detail):
            NoticeView(lines: lines, detail: detail, open: $folds[.notice(entry)])
        case let .surface(entry, surface, call):
            SurfaceView(key: session, id: surface, call: call)
                .id(entry)
        default:
            EmptyView()
        }
    }
}

/// The person's message, on the trailing side, with the bot's reaction.
private struct PersonBubble: View {
    let entry: UInt32
    let text: String
    let images: [ImageRef]
    let reaction: BotReaction?
    @ScaledLayout private var layout

    var body: some View {
        VStack(alignment: .trailing, spacing: layout[Space.compact]) {
            PictureTiles(images: images, label: "Attached image", alignment: .trailing)
            if !text.isEmpty {
                Markdown(text: text, entry: entry)
                    .font(.subheadline)
                    .padding(.horizontal, layout[TranscriptLayout.promptHorizontalInset])
                    .padding(.vertical, layout[TranscriptLayout.promptVerticalInset])
                    .background(Color.rhoAccent.opacity(0.12), in: .rect(cornerRadius: Radius.promptBubble.points))
                    .overlay(alignment: .bottomLeading) { ReactionMark(reaction: reaction) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, layout[TranscriptLayout.promptOuterMargin])
        .accessibilityIdentifier("own-message")
    }
}

/// A message the bot sent, or wrote and did not send, on the incoming side.
private struct IncomingBubble: View {
    let entry: UInt32
    let text: String
    let mentions: String
    let reaction: BotReaction?
    @ScaledLayout private var layout

    var body: some View {
        VStack(alignment: .leading, spacing: layout[Space.part]) {
            if !mentions.isEmpty {
                Text(mentions)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !text.isEmpty {
                Markdown(text: text, entry: entry)
                    .font(.subheadline)
            }
        }
        .padding(.horizontal, layout[TranscriptLayout.promptHorizontalInset])
        .padding(.vertical, layout[TranscriptLayout.promptVerticalInset])
        .overlay {
            RoundedRectangle(cornerRadius: Radius.promptBubble.points)
                .strokeBorder(.secondary.opacity(0.35), lineWidth: Stroke.hairline.points)
        }
        .overlay(alignment: .bottomTrailing) { ReactionMark(reaction: reaction) }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, layout[TranscriptLayout.promptOuterMargin])
        .accessibilityIdentifier("bot-post")
    }
}

/// Discord messages the turn read: plain text, the writer's name, earlier
/// ones folded the way rho-ui folds them.
private struct DiscordMessages: View {
    let entry: UInt32
    let messages: [DiscordChatLine]
    let folded: UInt32
    let olderLeftOut: Bool
    let approval: String?
    let reaction: BotReaction?
    @Binding var open: Bool
    @ScaledLayout private var layout

    var body: some View {
        let shown = open ? messages : Array(messages.dropFirst(Int(folded)))
        VStack(alignment: .leading, spacing: layout[Space.group]) {
            if folded > 0 {
                FoldButton(open: $open) {
                    Text(folded == 1 ? "1 earlier message" : "\(folded) earlier messages")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("discord-earlier")
            }
            if olderLeftOut, open || folded == 0 {
                Text("Older messages left out")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let approval {
                Text(approval)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { index, message in
                let last = index + 1 == shown.count
                VStack(alignment: .leading, spacing: layout[Space.part]) {
                    HStack(spacing: layout[Space.compact]) {
                        Text(message.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        if message.bot {
                            Text("Bot")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, layout[Pill.padX])
                                .padding(.vertical, layout[Pill.padY])
                                .background(.fill.tertiary, in: .capsule)
                        }
                    }
                    Text(message.text)
                        .font(.subheadline)
                        .padding(.horizontal, layout[TranscriptLayout.promptHorizontalInset])
                        .padding(.vertical, layout[TranscriptLayout.promptVerticalInset])
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.promptBubble.points)
                                .strokeBorder(.secondary.opacity(0.35), lineWidth: Stroke.hairline.points)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if last { ReactionMark(reaction: reaction) }
                        }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(message.name)\(message.bot ? " (bot)" : ""): \(message.text)")
                .accessibilityIdentifier("discord-message")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(entry)
    }
}

/// The reaction on a bubble's edge.
private struct ReactionMark: View {
    let reaction: BotReaction?
    @ScaledLayout private var layout

    var body: some View {
        if let reaction {
            Text(reaction.shown)
                .font(.system(size: layout[TranscriptLayout.reaction]))
                .padding(layout[Space.part])
                .background(.background, in: .capsule)
                .offset(y: layout[Space.group])
                .accessibilityLabel(reaction.label)
        }
    }
}

/// A newly delivered reply rises and fades in once.
private struct Arrival: ViewModifier {
    let play: Bool
    @State private var shown = false
    @ScaledLayout private var layout

    func body(content: Content) -> some View {
        let rise = play && !shown ? layout[TranscriptLayout.arrivalRise] : 0
        content
            .offset(y: rise)
            .opacity(play && !shown ? 0.2 : 1)
            .onAppear {
                guard play else { return }
                withAnimation(.easeOut(duration: 0.2)) { shown = true }
            }
    }
}

/// The mascot above a bot chat's composer, only while the bot works or
/// types. When that ends it fades out in place, then leaves.
struct BotActivityLine: View {
    let face: BotFace
    let activity: BotChatActivity?
    let frozenClock: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledLayout private var layout
    @State private var held: BotChatActivity?
    @State private var fading = false

    var body: some View {
        Group {
            if let shown = activity ?? held {
                HStack(spacing: layout[Space.sibling]) {
                    AnimatedBotFace(
                        face: face,
                        size: BotFaceSize.session,
                        typing: shown == .typing,
                        frozenClock: frozenClock
                    )
                    if shown == .typing {
                        TypingDots(still: reduceMotion || frozenClock != nil)
                    }
                    Spacer()
                }
                .opacity(fading ? 0 : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(shown == .typing ? "Typing" : "Working")
                .accessibilityIdentifier("bot-session-mascot")
            }
        }
        .onChange(of: activity) { _, next in
            if let next {
                held = next
                fading = false
            } else if held != nil {
                if reduceMotion {
                    held = nil
                    fading = false
                } else {
                    withAnimation(.easeOut(duration: 0.3)) {
                        fading = true
                    } completion: {
                        if activity == nil {
                            held = nil
                            fading = false
                        }
                    }
                }
            }
        }
        .onAppear { held = activity }
    }
}

/// Three dots beside a typing face. Reduced motion keeps them lit.
private struct TypingDots: View {
    let still: Bool
    @ScaledLayout private var layout

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: still)) { context in
            let phase = still ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            HStack(spacing: layout[Space.part]) {
                ForEach([0.0, 0.15, 0.3], id: \.self) { offset in
                    let pulse = (1 - cos((phase - offset) * .pi * 2)) / 2
                    Circle()
                        .fill(.secondary)
                        .frame(width: layout[Row.checkDot], height: layout[Row.checkDot])
                        .opacity(still ? 1 : 0.35 + 0.65 * pulse)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension BotChatRow {
    /// The entry this row starts at, for the transcript's scroll marker.
    var entry: UInt32 {
        switch self {
        case let .person(entry, _, _, _),
             let .discord(entry, _, _, _, _, _),
             let .post(entry, _, _, _),
             let .unsent(entry, _),
             let .ending(entry, _, _):
            entry
        case let .detail(row):
            row.entry
        }
    }
}
