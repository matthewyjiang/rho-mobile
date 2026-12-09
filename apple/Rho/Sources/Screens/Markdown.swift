import SwiftUI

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
                            .monospaced()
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
        // Text sets code in its own monospaced face, at the size around it.
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].backgroundColor = Color(uiColor: .tertiarySystemFill)
        }
        return text
    }
}
