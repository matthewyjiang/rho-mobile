import SwiftUI

/// A growing form field whose hint can wrap.
struct WrappingField: View {
    let hint: String
    @Binding var text: String
    let lines: ClosedRange<Int>
    let focus: FocusState<Bool>.Binding
    let identifier: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(hint)
                    .foregroundStyle(.placeholder)
                    .accessibilityHidden(true)
            }
            TextField(hint, text: $text, prompt: Text(""), axis: .vertical)
                .lineLimit(lines)
                .focused(focus)
                .accessibilityIdentifier(identifier)
                .accessibilityLabel(hint)
        }
    }
}

/// The editor scrolls the complete draft. Only the sizing text grows;
/// once six paragraphs are present, it needn't lay out the draft at all.
struct PromptEditor: View {
    let hint: String
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    private let lines = 6

    private var sizingText: String {
        let breaks = lines - 1
        if text.utf8.lazy.filter({ $0 == 10 }).prefix(breaks).count == breaks {
            return String(repeating: "\n", count: breaks)
        }
        return text.isEmpty ? " " : text
    }

    var body: some View {
        Text(verbatim: sizingText)
            .lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                if text.isEmpty {
                    Text(hint)
                        .lineLimit(1)
                        .foregroundStyle(.placeholder)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, ComposerLayout.linePadding.points)
            .padding(.vertical, ComposerLayout.textInset.points)
            .overlay {
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .focused(focus)
                    .accessibilityIdentifier("Composer")
                    .accessibilityLabel(hint)
            }
    }
}
