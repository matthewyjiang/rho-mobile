import SwiftUI

/// The field a prompt is written in, with its buttons: the session
/// screen's, and the start sheet's for a session's first prompt.
struct Composer: View {
    /// One of the composer's buttons.
    struct Action {
        let title: String
        let enabled: Bool
        let run: @MainActor () -> Void
    }

    let hint: String
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    /// Stops the running turn; none while no turn runs.
    var stop: Action?
    /// Sends the text; none hides it.
    var send: Action?
    /// What is under way in place of Send, as "Sending".
    var busy: String?

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            WrappingField(hint: hint, text: $text, lines: 1 ... 6, focus: focus, identifier: "Composer")
                .padding(.leading, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: fieldHeight, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture { focus.wrappedValue = true }
            if let stop {
                Button(stop.title, systemImage: "stop.fill", action: stop.run)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .tint(Color.rhoDanger)
                    .disabled(!stop.enabled)
            }
            if let busy {
                ProgressView()
                    .frame(width: touchTarget, height: touchTarget)
                    .accessibilityLabel(busy)
            } else if let send {
                Button(send.title, systemImage: "arrow.up", action: send.run)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .disabled(!send.enabled)
            }
        }
        .controlSize(.large)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
    }
}
