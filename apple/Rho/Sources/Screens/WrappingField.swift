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
        // Even at one glyph per point across a 440 pt iPhone, this sample
        // fills the viewport. Only the hidden ruler uses it, never the editor.
        let sample = text.prefix(lines * 440)
        if sample.lazy.filter(\.isNewline).prefix(lines - 1).count == lines - 1 {
            return String(repeating: "\n", count: lines - 1)
        }
        return text.isEmpty ? " " : String(sample)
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
