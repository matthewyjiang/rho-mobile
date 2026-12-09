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
        HStack(alignment: .bottom, spacing: 0) {
            WrappingField(hint: hint, text: $text, lines: 1 ... 6, focus: focus, identifier: "Composer")
                .padding(.leading, 18)
                .padding(.trailing, 8)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: fieldHeight, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture { focus.wrappedValue = true }
            Group {
                if let stop {
                    GlyphButton(title: stop.title, symbol: "stop.circle.fill", tint: .rhoDanger, action: stop.run)
                        .disabled(!stop.enabled)
                }
                if let busy {
                    ProgressView()
                        .frame(width: touchTarget, height: touchTarget)
                        .accessibilityLabel(busy)
                } else if let send {
                    GlyphButton(title: send.title, symbol: "arrow.up.circle.fill", tint: .accentColor, action: send.run)
                        .disabled(!send.enabled)
                }
            }
            // On a field of one line, centered in it; on more, at its foot.
            .frame(minHeight: fieldHeight)
        }
        .padding(.trailing, 4)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Composer bar")
    }
}

/// A composer's round button, as Messages draws Send: a filled circle about
/// 30 pt across, scaling with the text, in a 44 pt target. Gray while it
/// can't be pressed.
private struct GlyphButton: View {
    let title: String
    /// A filled circle's symbol, such as `arrow.up.circle.fill`.
    let symbol: String
    let tint: Color
    let action: @MainActor () -> Void
    @ScaledMetric(relativeTo: .body) private var glyph = 30.0
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            // The target is the label's: the frame inside it.
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: glyph))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, enabled ? tint : Color(uiColor: .systemGray3))
                .frame(minWidth: touchTarget, minHeight: touchTarget)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
