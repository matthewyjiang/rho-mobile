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

    /// A button's filled circle, as Messages draws Send: about 30 pt
    /// across, scaling with the text.
    @ScaledMetric(relativeTo: .body) private var glyph = 30.0
    /// How far a button's circle sits in from the field's edge.
    private static let inset: CGFloat = 10

    /// The square the last button fills: its circle with the inset around
    /// it, never under a 44 pt target. The field's end is rounded by half
    /// of it, so that circle shares its corner's centre: inset alike from
    /// the bottom and the trailing edge, and on one line from the top too.
    private var end: CGFloat { max(touchTarget, glyph + 2 * Self.inset) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            WrappingField(hint: hint, text: $text, lines: 1 ... 6, focus: focus, identifier: "Composer")
                .padding(.leading, 18)
                .padding(.trailing, 8)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: end, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture { focus.wrappedValue = true }
            if let stop {
                // Last, it fills the end as Send does; before Send or the
                // spinner, it is as tall but only as wide as its circle, so
                // the field keeps its width at AX sizes.
                let last = send == nil && busy == nil
                GlyphButton(
                    title: stop.title, symbol: "stop.circle.fill", tint: .rhoDanger, glyph: glyph,
                    target: CGSize(width: last ? end : max(touchTarget, glyph), height: end), action: stop.run
                )
                .disabled(!stop.enabled)
            }
            if let busy {
                ProgressView()
                    .frame(width: end, height: end)
                    .accessibilityLabel(busy)
            } else if let send {
                GlyphButton(
                    title: send.title, symbol: "arrow.up.circle.fill", tint: .accentColor, glyph: glyph,
                    target: CGSize(width: end, height: end), action: send.run
                )
                .disabled(!send.enabled)
            }
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: end / 2, style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Composer bar")
    }
}

/// A composer's round button: a filled circle `glyph` across, centred in
/// its `target`. Gray while it can't be pressed.
private struct GlyphButton: View {
    let title: String
    /// A filled circle's symbol, such as `arrow.up.circle.fill`.
    let symbol: String
    let tint: Color
    let glyph: CGFloat
    let target: CGSize
    let action: @MainActor () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            // The target is the label's: the frame inside it.
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: glyph))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, enabled ? tint : Color(uiColor: .systemGray3))
                .frame(width: target.width, height: target.height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
