import RhoMobileCore
import SwiftUI

/// One transcript entry, as `TranscriptEntry` carries it.
struct EntryView: View {
    let entry: TranscriptEntry

    var body: some View {
        switch entry {
        case let .user(text):
            Markdown(text: text)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.fill.secondary, in: .rect(cornerRadius: 18))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
        case let .agent(text):
            Markdown(text: text)
                .frame(maxWidth: .infinity, alignment: .leading)
        case let .thought(text):
            Folded {
                Label("Thought", systemImage: "brain")
            } content: {
                Text(text).foregroundStyle(.secondary)
            }
        case let .tool(line, status, output):
            Folded {
                Label {
                    Text(line)
                        .font(.subheadline.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    ToolStatusIcon(status: status)
                }
            } content: {
                ScrollView(.horizontal) {
                    Text(output.isEmpty ? " " : output)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                        .padding(10)
                }
                .background(.fill.quaternary, in: .rect(cornerRadius: 10))
            }
        case let .plain(text):
            if !text.isEmpty {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// A one-line row that opens to show what it folds: tool output, thoughts.
private struct Folded<Header: View, Content: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy) { open.toggle() }
            } label: {
                HStack(spacing: 6) {
                    header
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .frame(minHeight: touchTarget)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if open { content }
        }
    }
}

private struct ToolStatusIcon: View {
    let status: ToolState

    var body: some View {
        switch status {
        case .pending: Image(systemName: "hourglass").foregroundStyle(Color.rhoNeedsYou)
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark").foregroundStyle(Color.rhoSuccess)
        case .failed: Image(systemName: "xmark").foregroundStyle(Color.rhoDanger)
        case .cancelled: Image(systemName: "stop.fill").foregroundStyle(.secondary)
        }
    }
}

/// Markdown as the transcript shows it: inline styles, and fenced code as
/// a block that scrolls sideways. Interim until M5 picks a renderer.
struct Markdown: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case let .prose(prose):
                    Text(Self.inline(prose))
                        .textSelection(.enabled)
                case let .code(code):
                    ScrollView(.horizontal) {
                        Text(code)
                            .font(.subheadline.monospaced())
                            .padding(12)
                    }
                    .background(.fill.quaternary, in: .rect(cornerRadius: 10))
                }
            }
        }
    }

    enum Block { case prose(String), code(String) }

    static func blocks(_ text: String) -> [Block] {
        text.components(separatedBy: "```").enumerated().compactMap { index, part in
            if index.isMultiple(of: 2) {
                let prose = part.trimmingCharacters(in: .whitespacesAndNewlines)
                return prose.isEmpty ? nil : .prose(prose)
            }
            // The fence's first line names the language.
            let code = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            return .code(code.count > 1 ? String(code[1]).trimmingCharacters(in: .newlines) : part)
        }
    }

    static func inline(_ prose: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var text = (try? AttributedString(markdown: prose, options: options)) ?? AttributedString(prose)
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].font = .body.monospaced()
            text[run.range].backgroundColor = Color(uiColor: .tertiarySystemFill)
        }
        return text
    }
}
