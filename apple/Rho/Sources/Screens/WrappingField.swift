import SwiftUI

/// A text field that grows as its text does and whose hint wraps like
/// that text. A vertical field's own hint stays on one line: at AX2,
/// "Reason to deny (optional)" read "Reason to deny (opti…" and "Ask Rho
/// to do something" read "Ask Rho to do so…".
struct WrappingField: View {
    let hint: String
    @Binding var text: String
    let lines: ClosedRange<Int>
    let focus: FocusState<Bool>.Binding
    /// The field's, for the UI tests.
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
                // The blank prompt leaves the system label empty; the
                // wrapping hint above is what it says.
                .accessibilityLabel(hint)
        }
    }
}
