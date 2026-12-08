import RhoMobileCore
import SwiftUI

/// A row's moves (`ListRow.moves`), as rho-ui's sidebar offers them, in its
/// swipe actions and its context menu: Settle and Snooze to the left, Pin
/// or Restore to the right. The session's daemon keeps each, so the
/// desktop shows the same.
struct SessionMoves: ViewModifier {
    @Environment(Store.self) private var store
    let row: ListRow
    @State private var snoozing = false

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if row.moves.contains(.settle) {
                    MoveButton(step: .settle, perform: perform)
                        .tint(.rhoSuccess)
                }
                if row.moves.contains(where: \.isSnooze) {
                    Button("Snooze", systemImage: "alarm") { snoozing = true }
                        .tint(.rhoBlue)
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if row.moves.contains(.restore) {
                    MoveButton(step: .restore, perform: perform)
                        .tint(.rhoBlue)
                }
                if let pin = row.moves.first(where: \.isPin) {
                    MoveButton(step: pin, perform: perform)
                        .tint(.orange)
                }
            }
            .contextMenu {
                MoveMenu(moves: row.moves, perform: perform)
            }
            .confirmationDialog("Snooze", isPresented: $snoozing) {
                ForEach(row.moves.filter(\.isSnooze), id: \.self) { step in
                    Button(step.word) { perform(step) }
                }
            }
    }

    private func perform(_ step: SessionMove) {
        store.move(row.key, to: step)
    }
}

extension View {
    /// The moves `row` offers, in its swipe actions and context menu.
    func sessionMoves(_ row: ListRow) -> some View {
        modifier(SessionMoves(row: row))
    }
}

/// The moves as menu items, as rho-ui's row menu lists them: Pin or Unpin,
/// the Snooze submenu, then Settle or Restore.
struct MoveMenu: View {
    let moves: [SessionMove]
    let perform: (SessionMove) -> Void

    var body: some View {
        if let pin = moves.first(where: \.isPin) {
            MoveButton(step: pin, perform: perform)
        }
        let snoozes = moves.filter(\.isSnooze)
        if !snoozes.isEmpty {
            Menu("Snooze", systemImage: "alarm") {
                ForEach(snoozes, id: \.self) { step in
                    Button(step.word) { perform(step) }
                }
            }
        }
        ForEach(moves.filter { !$0.isPin && !$0.isSnooze }, id: \.self) { step in
            MoveButton(step: step, perform: perform)
        }
    }
}

/// One move, as its menu item or swipe action.
struct MoveButton: View {
    let step: SessionMove
    let perform: (SessionMove) -> Void

    var body: some View {
        Button(step.word, systemImage: step.symbol) { perform(step) }
    }
}

// rho-ui's words and icons (`sidebar.rs`: `ShelfAction::label` and
// `icon`, `SNOOZES`, `row_menu`'s pin).
extension SessionMove {
    var word: String {
        switch self {
        case .pin: "Pin"
        case .unpin: "Unpin"
        case .snooze(.hour): "1 hour"
        case .snooze(.fourHours): "4 hours"
        case .snooze(.day): "1 day"
        case .settle: "Settle"
        case .restore: "Restore"
        }
    }

    var symbol: String {
        switch self {
        case .pin: "pin" // Pin
        case .unpin: "pin.slash" // PinOff
        case .snooze: "alarm" // AlarmClock
        case .settle: "checkmark" // Check
        case .restore: "arrow.uturn.backward" // Undo2
        }
    }

    var isPin: Bool { self == .pin || self == .unpin }

    var isSnooze: Bool { if case .snooze = self { true } else { false } }
}
