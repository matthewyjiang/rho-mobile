import SwiftUI

/// What a step opens to: a thought's whole text, or a call's whole label,
/// notes, output and diffs.
struct StepDetails: View {
    let step: WorkStep

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch step {
            case let .thought(_, text):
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
                ForEach(Array(tool.diffs.enumerated()), id: \.offset) { PatchView(diff: $1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ToolBodyView: View {
    let content: ToolBody

    var body: some View {
        switch content {
        case .none: EmptyView()
        case let .text(text), let .code(_, text): Output { Text(text) }
        case let .markdown(text): Markdown(text: text).font(.subheadline)
        case let .search(lines):
            Output {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        switch line {
                        case let .file(path): Text(path).fontWeight(.semibold).foregroundStyle(.primary)
                        case let .hit(number, text):
                            Text("\(Text("\(number)").foregroundStyle(.tertiary))  \(text)")
                        case let .note(text): Text(text).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }
}

/// A patch, its added and removed lines marked.
private struct PatchView: View {
    let diff: FileDiff

    var body: some View {
        Output {
            VStack(alignment: .leading, spacing: 0) {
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

    var body: some View {
        ScrollView(.horizontal) {
            content
                .font(.footnote.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(10)
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: 10))
    }
}
