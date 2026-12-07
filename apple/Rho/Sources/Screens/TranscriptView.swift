import RhoMobileCore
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

/// Something in a transcript that opens: rho-ui's `Fold`, with turns.
enum Fold: Hashable {
    /// A finished turn's working, by turn index.
    case turn(Int)
    /// A work row's steps, by row index.
    case row(Int)
    /// A step's details, by its row's index and its place in the row.
    case step(row: Int, step: Int)
}

/// A session's rows, turn by turn. Under each prompt a header says
/// "Working for 38s" while the turn runs; once it finishes, "Worked for
/// 39s", and the turn's working folds behind it, leaving the reply below.
struct TranscriptView: View {
    let timeline: SessionTimeline
    @Binding var folds: Folds
    /// How long a finished turn took, by its prompt's message ID, where
    /// this app timed it.
    let took: (String) -> Duration?
    /// The clock a running turn's time counts to.
    let now: Date

    var body: some View {
        ForEach(timeline.preamble.indices, id: \.self) { row($0) }
        ForEach(timeline.turns.indices, id: \.self) { turn($0) }
        TurnLine(state: timeline.state)
    }

    @ViewBuilder private func turn(_ index: Int) -> some View {
        let turn = timeline.turns[index]
        let running = timeline.running.flatMap { Int($0.turn) == index ? $0 : nil }
        let rows = turn.rows.indices
        if let prompt = rows.first {
            row(prompt)
        }
        if let running {
            TurnHeader(label: "Working for \(runningTime(since: running.since))")
        } else if turn.working != nil {
            Button {
                withAnimation(.snappy) { folds[.turn(index)].toggle() }
            } label: {
                TurnHeader(label: worked(turn), open: folds[.turn(index)])
            }
            .buttonStyle(.plain)
        }
        ForEach(rows.dropFirst(), id: \.self) { ix in
            if running != nil || folds[.turn(index)] || !isFolded(ix, in: turn) {
                row(ix)
            }
        }
    }

    /// Whether row `ix` of finished `turn` folds behind its header.
    private func isFolded(_ ix: Int, in turn: Turn) -> Bool {
        guard turn.working?.indices.contains(ix) == true else { return false }
        if case .pinned = timeline.rows[ix] { return false }
        return true
    }

    private func worked(_ turn: Turn) -> String {
        guard case let .user(id, _) = timeline.rows[Int(turn.rows.start)], let took = took(id) else {
            return "Worked"
        }
        return "Worked for \(tookTime(took))"
    }

    private func runningTime(since: Int64) -> String {
        hms(max(0, Int64(now.timeIntervalSince1970) - since))
    }

    @ViewBuilder private func row(_ ix: Int) -> some View {
        switch timeline.rows[ix] {
        case let .user(_, text):
            Markdown(text: text)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.fill.secondary, in: .rect(cornerRadius: 18))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
        case let .agent(text):
            Markdown(text: text)
                .frame(maxWidth: .infinity, alignment: .leading)
        case let .plain(text), let .pinned(text):
            if !text.isEmpty {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case let .work(work):
            // The newest row of a running turn is still being written.
            let live = timeline.running != nil && ix == timeline.rows.count - 1
            WorkRowView(row: work, index: ix, live: live, folds: $folds)
        }
    }
}

/// A turn's header, under its prompt, with a rule to its right: how long
/// it has worked, and once it finishes, whether its working shows.
private struct TurnHeader: View {
    let label: String
    /// Nil while the turn runs, when its working doesn't fold.
    var open: Bool?

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .monospacedDigit()
                .layoutPriority(1)
            if let open { Chevron(open: open) }
            VStack { Divider() }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(minHeight: touchTarget)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityValue(open.map { $0 ? "Open" : "Folded" } ?? "")
    }
}

/// How long a finished turn took, as the desktop says it (rho-ui's
/// `time::took`): "400ms" under a second, tenths under ten ("4.3s"),
/// then "38s", "1m 20s".
private func tookTime(_ duration: Duration) -> String {
    let millis = duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000
    if millis < 1000 { return "\(max(millis, 1))ms" }
    if millis < 10000 {
        let tenths = (millis + 50) / 100
        return "\(tenths / 10).\(tenths % 10)s"
    }
    return hms((millis + 500) / 1000)
}

/// "38s", "1m 20s", "2h 5m": units with nothing in them left out
/// (rho-ui's `time::hms`).
private func hms(_ seconds: Int64) -> String {
    guard seconds >= 60 else { return "\(seconds)s" }
    return [(seconds / 3600, "h"), (seconds % 3600 / 60, "m"), (seconds % 60, "s")]
        .filter { $0.0 > 0 }
        .map { "\($0.0)\($0.1)" }
        .joined(separator: " ")
}

/// The line under the last row: how the last turn ended, or that it
/// waits on you. A running turn's header says it runs.
private struct TurnLine: View {
    let state: TurnState

    var body: some View {
        switch state {
        case .needsYou:
            Label("Needs you", systemImage: "exclamationmark.circle")
                .font(.subheadline)
                .foregroundStyle(Color.rhoNeedsYou)
        case .cancelled:
            Label("Stopped", systemImage: "stop.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case let .failed(message), let .notRestored(message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(Color.rhoDanger)
        case .idle, .running:
            EmptyView()
        }
    }
}
