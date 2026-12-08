import RhoMobileCore
import SwiftUI

/// A session's rows, turn by turn. Under each prompt a header says
/// "Working for 38s" while the turn runs; once it finishes, "Worked for
/// 39s", and the turn's working folds behind it, leaving the reply below.
struct TranscriptView: View {
    let timeline: SessionTimeline
    @Binding var folds: Folds
    /// The time a running turn counts to, when the clock stands still, as
    /// in the mockups; nil follows the real one.
    let clock: Date?

    var body: some View {
        ForEach(timeline.preamble, id: \.self) { row($0) }
        ForEach(timeline.turns.indices, id: \.self) { turn($0) }
        // A turn whose prompt hasn't come back from the daemon yet.
        if let running = timeline.state.runningTurn, running.index == nil {
            WorkingHeader(turn: running, clock: clock)
        }
        TurnLine(state: timeline.state)
    }

    @ViewBuilder private func turn(_ index: Int) -> some View {
        let turn = timeline.turns[index]
        let running = timeline.state.runningTurn.flatMap { $0.index == UInt32(index) ? $0 : nil }
        let rows = turn.rows.indices
        if let prompt = rows.first {
            let fold = timeline.fold(of: turn)
            row(prompt)
            if let running {
                WorkingHeader(turn: running, clock: clock)
            } else if turn.working != nil {
                FoldButton(open: $folds[fold]) {
                    TurnHeader(label: worked(turn), open: folds[fold])
                }
            }
            ForEach(rows.dropFirst(), id: \.self) { ix in
                if running != nil || folds[fold] || !isFolded(ix, in: turn) {
                    row(ix)
                }
            }
        }
    }

    /// Whether row `ix` of finished `turn` folds behind its header: those
    /// of its working, but for the ones that stay showing, as compactions
    /// and children's cards do.
    private func isFolded(_ ix: Int, in turn: Turn) -> Bool {
        turn.working?.indices.contains(ix) == true && !turn.pinned.contains(UInt32(ix))
    }

    private func worked(_ turn: Turn) -> String {
        turn.took.map { "Worked for \(tookText(took: $0))" } ?? "Worked"
    }

    @ViewBuilder private func row(_ ix: Int) -> some View {
        switch timeline.rows[ix] {
        case let .user(entry, text, images):
            // Its images in a row against its edge, above its text, as the
            // desktop draws a prompt's attachments.
            VStack(alignment: .trailing, spacing: 6) {
                PictureTiles(images: images, label: "Attached image", alignment: .trailing)
                if !text.isEmpty {
                    Markdown(text: text, entry: entry)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.fill.secondary, in: .rect(cornerRadius: 18))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 48)
        case let .agent(entry, text):
            Markdown(text: text, entry: entry)
                .frame(maxWidth: .infinity, alignment: .leading)
        case let .notice(_, title, description):
            if !title.isEmpty || description != nil {
                VStack(alignment: .leading, spacing: 2) {
                    if !title.isEmpty { Text(title) }
                    if let description { Text(description).foregroundStyle(.tertiary) }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case let .compaction(_, before, after):
            Divided(label: before == after
                ? "Context unchanged by compaction" : "Context compacted · \(before) → \(after) messages")
        case let .child(_, label):
            Label(label, systemImage: "arrow.turn.down.right")
                .font(.subheadline)
                .lineLimit(2)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: touchTarget, alignment: .leading)
                .background(.fill.quaternary, in: .rect(cornerRadius: 12))
        case let .wake(_, returned):
            Label(wakeText(returned), systemImage: returned == 0 ? "bell" : "return.left")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: touchTarget, alignment: .leading)
        case .surface:
            // Only the desktop draws what a `ui` call shows.
            EmptyView()
        case let .work(work):
            // The newest row of a running turn is still being written.
            let live = timeline.state.runningTurn != nil && ix == timeline.rows.count - 1
            WorkRowView(row: work, live: live, folds: $folds)
        }
    }

    /// What began a turn the daemon began itself, as the desktop says it
    /// (rho-ui's `wake_line`, which names one returning agent; the core
    /// doesn't give its name).
    private func wakeText(_ returned: UInt32) -> String {
        switch returned {
        case 0: "Rho continued on its own"
        case 1: "An agent returned"
        default: "\(returned) agents returned"
        }
    }
}

/// A running turn's header: how long it has run, ticking each second, and
/// what holds it up, if anything does.
private struct WorkingHeader: View {
    let turn: RunningTurn
    let clock: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = clock ?? context.date
            let working = "Working for \(runningText(elapsed: max(0, now.timeIntervalSince(turn.since))))"
            TurnHeader(label: turn.delay.map { "\(working) · \(delayText($0, now: now))" } ?? working)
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
    }
}

/// A label between two rules, across the transcript, as the desktop draws
/// a compaction.
private struct Divided: View {
    let label: String

    var body: some View {
        HStack(spacing: 8) {
            VStack { Divider() }
            Text(label)
                .multilineTextAlignment(.center)
                .layoutPriority(1)
            VStack { Divider() }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(minHeight: touchTarget)
        .accessibilityElement(children: .combine)
    }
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
