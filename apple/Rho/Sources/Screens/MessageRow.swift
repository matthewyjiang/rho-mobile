import RhoMobileCore
import SwiftUI

/// A user message the person didn't write, as rho-ui's rail draws it
/// (`rail.rs`, `Line::of_message`): one row rather than a bubble. Another
/// session's chip names and opens it; rho's rows say why rho wrote. A tap
/// opens the message's Markdown and attachments under the row.
struct MessageRow: View {
    let entry: UInt32
    let text: String
    let images: [ImageRef]
    let origin: Origin
    let machine: String
    @Binding var open: Bool
    @ScaledLayout private var layout

    var body: some View {
        let line = self.line
        let dot = NoticeLine.dot(urgency: line.urgency, tone: line.tone)
        VStack(alignment: .leading, spacing: layout[Space.part]) {
            HStack(alignment: .firstTextBaseline, spacing: layout[Space.sibling]) {
                Image(systemName: dot.symbol)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(dot.color)
                    .accessibilityHidden(true)
                MessageRowLine(line: line, machine: machine, open: $open)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
            if open {
                RailDetail(identifier: "origin-message-detail") {
                    VStack(alignment: .leading, spacing: layout[Space.compact]) {
                        PictureTiles(images: images, label: "Attached image")
                        if !text.isEmpty {
                            Markdown(text: text, entry: entry)
                                .font(.footnote)
                        }
                    }
                }
            }
        }
    }

    /// The row rho-ui would write for this origin. An accent row carries
    /// someone's words, which read in the transcript's body color.
    private var line: MessageLine {
        // rho-ui-core: rail message wording, plain leads and sender titles
        // aren't shared yet; mirror rho-ui's rail.rs here. Textual doesn't
        // say whether an equation was a block, so one leads as its formula
        // where markdown-rs drops the block.
        switch origin {
        case let .session(id, _, title):
            return .words(
                Markdown.lead(text),
                sender: MessageLine.Sender(id: id, title: title ?? "Session \(id.prefix(8))")
            )
        case let .discord(asked):
            let latest = asked.messages.last?.text ?? text
            return .words("\(asked.name) in #\(asked.channel): \(latest)", sender: nil)
        case let .rho(notice):
            let text = switch notice {
            case .restart: "Rho restarted and continued the interrupted turn"
            case .notification: "Rho told the session what happened"
            case .other: "A message from rho"
            }
            return .rho(text)
        case .other:
            return .words(Markdown.lead(text), sender: nil)
        }
    }
}

/// What one origin row says.
private struct MessageLine {
    let text: String
    let urgency: Urgency
    let tone: NoticeTone
    let sender: Sender?

    private init(text: String, urgency: Urgency, tone: NoticeTone, sender: Sender?) {
        self.text = text
        self.urgency = urgency
        self.tone = tone
        self.sender = sender
    }

    /// Someone's first words, whether their sender is named or not.
    static func words(_ text: String, sender: Sender?) -> Self {
        Self(text: text, urgency: .notable, tone: .accent, sender: sender)
    }

    /// rho's account of a message it wrote.
    static func rho(_ text: String) -> Self {
        Self(text: text, urgency: .routine, tone: .neutral, sender: nil)
    }

    struct Sender {
        let id: String
        let title: String
    }
}

private struct MessageRowLine: View {
    let line: MessageLine
    let machine: String
    @Binding var open: Bool
    @ScaledLayout private var layout

    var body: some View {
        if let sender = line.sender {
            if open {
                HStack(spacing: layout[Space.sibling]) {
                    chip(sender)
                    Spacer()
                    FoldButton(open: $open) {
                        Chevron(open: open)
                            .frame(width: Control.hitArea.points)
                    }
                    .accessibilityLabel("Collapse message")
                    .accessibilityIdentifier("origin-message")
                }
            } else {
                VStack(alignment: .leading, spacing: layout[Space.part]) {
                    chip(sender)
                    rowButton
                }
            }
        } else {
            rowButton
        }
    }

    private func chip(_ sender: MessageLine.Sender) -> some View {
        NavigationLink(value: Route.session(SessionKey(machine: machine, id: sender.id))) {
            Label(sender.title, systemImage: "message")
                .lineLimit(1)
                .font(.caption.weight(.medium))
                .padding(.horizontal, layout[Pill.padX])
                .padding(.vertical, layout[Pill.padY])
                .background(.fill.tertiary, in: .capsule)
                .foregroundStyle(.secondary)
                .frame(minWidth: Control.hitArea.points, minHeight: Control.hitArea.points)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sender.title)
        .accessibilityIdentifier("origin-message-sender")
    }

    private var rowButton: some View {
        FoldButton(open: $open) {
            HStack(alignment: .firstTextBaseline, spacing: layout[Space.compact]) {
                Text(line.text)
                    .foregroundStyle(line.tone == .accent ? .primary : .secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(line.sender == nil ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Chevron(open: open)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("origin-message")
    }
}

/// A rail row's open body, inset under it in one quiet card.
struct RailDetail<Content: View>: View {
    let identifier: String
    @ViewBuilder let content: Content
    @ScaledLayout private var layout

    var body: some View {
        content
            .padding(.horizontal, layout[TranscriptLayout.noticeHorizontalInset])
            .padding(.vertical, layout[TranscriptLayout.noticeVerticalInset])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quaternary, in: .rect(cornerRadius: Radius.content.points))
            .accessibilityIdentifier(identifier)
    }
}

