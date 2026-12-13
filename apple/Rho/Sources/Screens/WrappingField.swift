import SwiftUI

/// A growing field. Form hints wrap; a composer hint must fit the empty editor.
struct WrappingField: View {
    let hint: String
    @Binding var text: String
    let lines: ClosedRange<Int>
    let focus: FocusState<Bool>.Binding
    /// The field's, for the UI tests.
    let identifier: String
    var wrapsHint = true

    var body: some View {
        if wrapsHint {
            ZStack(alignment: .topLeading) {
                placeholder
                field
            }
        } else {
            field.background(alignment: .leading) { placeholder.lineLimit(1) }
        }
    }

    private var field: some View {
        TextField(hint, text: $text, prompt: Text(""), axis: .vertical)
            .lineLimit(lines)
            .focused(focus)
            .accessibilityIdentifier(identifier)
            .accessibilityLabel(hint)
    }

    @ViewBuilder private var placeholder: some View {
        if text.isEmpty {
            Text(hint)
                .foregroundStyle(.placeholder)
                .accessibilityHidden(true)
        }
    }
}
