import SwiftUI

/// What a transcript has open. As on the desktop, everything starts
/// folded: a finished turn's working, a work row's steps, a step's details.
struct Folds: Hashable {
    var open: Set<Fold> = []

    /// Whether `fold` is open, as a binding.
    subscript(_ fold: Fold) -> Bool {
        get { open.contains(fold) }
        set { if newValue { open.insert(fold) } else { open.remove(fold) } }
    }
}

/// Something in a transcript that opens: rho-ui's `Fold`, with turns. Each
/// is keyed by the entry it starts at, which stays as rows stream in, older
/// history changes, or a reattach replays the session.
enum Fold: Hashable {
    /// A finished turn's working, by its prompt's entry.
    case turn(UInt32)
    /// A work row's steps, by the entry it starts at.
    case row(UInt32)
    /// A step's details, by its entry.
    case step(UInt32)
    /// A notice's or a card's body, by its entry.
    case notice(UInt32)
    /// The whole of a message another session or rho sent, by its entry.
    case message(UInt32)
}

/// What opens or folds something in a transcript, by tapping its line: a
/// touch target, however short the line.
struct FoldButton<Label: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var open: Bool
    @ViewBuilder let label: Label

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .smooth) { open.toggle() }
        } label: {
            label
                .frame(minHeight: Control.hitArea.points)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "Open" : "Folded")
    }
}

/// The chevron of something that opens: right when folded, down when open.
struct Chevron: View {
    let open: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .rotationEffect(.degrees(open ? 90 : 0))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}
