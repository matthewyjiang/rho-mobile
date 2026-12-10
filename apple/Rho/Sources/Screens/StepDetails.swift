import RhoMobileCore
import SwiftUI

/// What a step opens to: a thought's whole text, or a call's whole label,
/// notes, output, the images it returned, diffs, and the output the daemon
/// left out for its size.
struct StepDetails: View {
    let step: WorkStep

    var body: some View {
        VStack(alignment: .leading) {
            switch step {
            case let .thought(_, _, text):
                Markdown(text: text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case let .tool(tool):
                if let title = tool.title {
                    Text(title)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
                ForEach(Array(tool.facts.enumerated()), id: \.offset) { _, fact in
                    switch fact {
                    case let .note(text): Text(text).font(.footnote).foregroundStyle(.secondary)
                    case let .error(text): Text(text).font(.footnote).foregroundStyle(Color.rhoDanger)
                    case .changed, .stat: EmptyView()
                    }
                }
                ToolBodyView(content: tool.body)
                PictureTiles(images: tool.images, label: "Image")
                ForEach(Array(tool.diffs.enumerated()), id: \.offset) { PatchView(diff: $1) }
                ForEach(Array(tool.deferred.enumerated()), id: \.offset) { _, deferred in
                    Label(deferred.words, systemImage: "doc.badge.ellipsis")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ToolBodyView: View {
    let content: ToolBody
    @ScaledLayout private var layout

    var body: some View {
        switch content {
        case .none: EmptyView()
        case let .text(text), let .code(_, text): Output { Text(text) }
        case let .markdown(text): Markdown(text: text).font(.subheadline)
        case let .search(lines):
            Output {
                VStack(alignment: .leading, spacing: layout[Row.detail]) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        switch line {
                        case let .file(path): Text(path).fontWeight(.semibold).foregroundStyle(.primary)
                        case let .hit(number, text, matches):
                            Text("\(Text("\(number)").foregroundStyle(.tertiary))  \(Text(marked(text, matches)))")
                        case let .note(text): Text(text).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }
}

/// `text` with where a search matched it in bold, the accent's color:
/// `matches` are UTF-8 byte ranges, as rho-ui-core gives them.
private func marked(_ text: String, _ matches: [TextRange]) -> AttributedString {
    let bytes = Array(text.utf8)
    var marked = AttributedString()
    var at = 0
    for match in matches {
        let (start, end) = (Int(match.start), Int(match.end))
        guard at <= start, start <= end, end <= bytes.count else { continue }
        marked += AttributedString(String(decoding: bytes[at ..< start], as: UTF8.self))
        var hit = AttributedString(String(decoding: bytes[start ..< end], as: UTF8.self))
        hit.inlinePresentationIntent = .stronglyEmphasized
        hit.foregroundColor = Color.rhoAccent
        marked += hit
        at = end
    }
    marked += AttributedString(String(decoding: bytes[at...], as: UTF8.self))
    return marked
}

private extension DeferredOutput {
    /// What it is and how big: "Image · 2.1 MB".
    var words: String {
        let what = switch kind {
        case .text: "Output"
        case .image: "Image"
        case .diff: "Diff"
        }
        return "\(what) · \(Int64(bytes).formatted(.byteCount(style: .file)))"
    }
}

/// A patch, its added and removed lines marked.
private struct PatchView: View {
    let diff: FileDiff

    var body: some View {
        Output {
            VStack(alignment: .leading, spacing: Space.joined.points) {
                let lines = diff.patch.split(separator: "\n", omittingEmptySubsequences: false)
                let marks = Mark.of(lines)
                ForEach(Array(lines.enumerated()), id: \.offset) { n, line in
                    let mark = marks[n]
                    Text(line.isEmpty ? " " : String(line))
                        .foregroundStyle(mark.color)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(mark.background)
                }
            }
        }
    }

    /// What a patch line is.
    private enum Mark {
        case added, removed, header, context

        /// Each line's mark: a file's header runs to its first hunk, so a
        /// removed `-- comment` inside one is a removal.
        static func of(_ lines: [Substring]) -> [Mark] {
            var inHunk = false
            return lines.map { line in
                if line.hasPrefix("diff ") { inHunk = false }
                if line.hasPrefix("@@") {
                    inHunk = true
                    return .header
                }
                guard inHunk else { return .header }
                return if line.hasPrefix("+") { .added } else if line.hasPrefix("-") { .removed } else { .context }
            }
        }

        var color: Color {
            switch self {
            case .added: .rhoSuccess
            case .removed: .rhoDanger
            case .header: .secondary
            case .context: .primary
            }
        }

        var background: Color {
            switch self {
            case .added: Color.rhoSuccess.opacity(0.12)
            case .removed: Color.rhoDanger.opacity(0.12)
            case .header, .context: .clear
            }
        }
    }
}

/// Monospaced output in a box that scrolls sideways.
private struct Output<Content: View>: View {
    @ViewBuilder let content: Content
    @ScaledLayout private var layout

    var body: some View {
        ScrollView(.horizontal) {
            content
                .font(.footnote.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(layout[BoxLayout.outputInset])
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: Radius.content.points))
    }
}
