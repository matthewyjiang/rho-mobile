import RhoMobileCore
import SwiftUI

/// What a transcript has open. As on the desktop, everything starts
/// folded: a finished turn's working, a work row's steps, a step's details.
struct Folds: Equatable {
    /// The finished turns whose working shows, by index.
    var turns: Set<Int> = []
    /// The work rows whose steps are listed, by row index.
    var rows: Set<Int> = []
    /// The steps whose details show.
    var steps: Set<StepID> = []
}

/// A step, by its work row's index and its place in the row.
struct StepID: Hashable {
    let row: Int
    let step: Int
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

    /// Whether `turn` is the one running.
    private func isLive(_ turn: Int) -> Bool {
        timeline.running && turn == timeline.turns.count - 1
    }

    @ViewBuilder private func turn(_ index: Int) -> some View {
        let turn = timeline.turns[index]
        let live = isLive(index)
        let rows = turn.rows.indices
        if let prompt = rows.first {
            row(prompt)
        }
        if live || turn.working != nil {
            TurnHeader(label: header(turn, live: live), open: live ? nil : folds.turns.contains(index)) {
                folds.turns.formSymmetricDifference([index])
            }
        }
        ForEach(rows.dropFirst(), id: \.self) { ix in
            let folded = !live && !folds.turns.contains(index) && turn.working?.indices.contains(ix) == true
            if !folded { row(ix) }
        }
    }

    private func header(_ turn: Turn, live: Bool) -> String {
        if live {
            let since = Date(timeIntervalSince1970: TimeInterval(timeline.since ?? Int64(now.timeIntervalSince1970)))
            return "Working for \(runningTime(.seconds(max(0, now.timeIntervalSince(since)))))"
        }
        guard case let .user(id, _) = timeline.rows[Int(turn.rows.start)], let took = took(id) else {
            return "Worked"
        }
        return "Worked for \(tookTime(took))"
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
        case let .plain(text):
            if !text.isEmpty {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case let .work(work):
            // The newest row of a running turn is still being written.
            let live = timeline.running && ix == timeline.rows.count - 1
            WorkRowView(row: work, index: ix, live: live, folds: $folds)
        }
    }
}

/// A turn's header, under its prompt: how long it has worked, and, once
/// it finishes, the fold of its working.
private struct TurnHeader: View {
    let label: String
    /// Whether its working shows; nil while the turn runs, when it can't fold.
    let open: Bool?
    let toggle: () -> Void

    var body: some View {
        if let open {
            Button {
                withAnimation(.snappy) { toggle() }
            } label: {
                line(open: open)
            }
            .buttonStyle(.plain)
        } else {
            line(open: nil)
        }
    }

    private func line(open: Bool?) -> some View {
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
    }
}

/// A run of tool calls and thoughts: one line summing it up, which opens
/// into a line per step. While its turn runs and it is folded, the line
/// shows the newest step instead. A row of one step is that step's line.
private struct WorkRowView: View {
    let row: WorkRow
    let index: Int
    let live: Bool
    @Binding var folds: Folds
    @ScaledMetric(relativeTo: .subheadline) private var iconColumn = WorkLayout.iconColumn

    var body: some View {
        if row.steps.count == 1, let only = row.steps.first {
            step(only, at: 0)
        } else {
            let listed = folds.rows.contains(index)
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.snappy) { folds.rows.formSymmetricDifference([index]) }
                } label: {
                    WorkLine(open: listed) {
                        if live { ProgressView().controlSize(.small) } else { summaryIcon }
                    } label: {
                        Text(live && !listed ? row.steps.last.map(stepLabel) ?? "" : row.summary.text)
                    }
                }
                .buttonStyle(.plain)
                if listed {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(row.steps.indices, id: \.self) { step(row.steps[$0], at: $0) }
                    }
                    .padding(.leading, iconColumn + WorkLayout.gap)
                }
            }
        }
    }

    private func step(_ step: WorkStep, at position: Int) -> some View {
        let id = StepID(row: index, step: position)
        return StepView(step: step, open: Binding {
            folds.steps.contains(id)
        } set: { open in
            if open { folds.steps.insert(id) } else { folds.steps.remove(id) }
        })
    }

    /// How the worst call ended, if badly, else what the row mostly did.
    @ViewBuilder private var summaryIcon: some View {
        if let ended = row.worstEnding, let icon = EndedIcon(status: ended) {
            icon
        } else {
            LeadIcon(lead: row.summary.lead ?? .tool(.think))
        }
    }
}

/// One step: its line, which opens into its details.
private struct StepView: View {
    let step: WorkStep
    @Binding var open: Bool
    @ScaledMetric(relativeTo: .subheadline) private var iconColumn = WorkLayout.iconColumn

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy) { open.toggle() }
            } label: {
                WorkLine(open: hasDetails ? open : nil) {
                    icon
                } label: {
                    // An open thought's text is right below.
                    if case .thought = step, open { Text("Thought") } else { Text(stepLabel(step)) }
                } facts: {
                    if case let .tool(tool) = step { LineFacts(facts: tool.facts) }
                }
            }
            .buttonStyle(.plain)
            .disabled(!hasDetails)
            if open, hasDetails {
                StepDetails(step: step)
                    .padding(.leading, iconColumn / 2 + WorkLayout.gap)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(.separator).frame(width: 1).padding(.leading, iconColumn / 2)
                    }
                    .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder private var icon: some View {
        switch step {
        case .thought: LeadIcon(lead: .tool(.think))
        case let .tool(tool):
            switch tool.status {
            case .pending, .running: ProgressView().controlSize(.small)
            case .done: LeadIcon(lead: tool.lead)
            case .failed, .cancelled: EndedIcon(status: tool.status)
            }
        }
    }

    private var hasDetails: Bool {
        switch step {
        case let .thought(_, text): !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case let .tool(tool):
            tool.body.isSome || !tool.diffs.isEmpty || tool.kind == .execute
                || tool.facts.contains { if case .note = $0 { true } else if case .error = $0 { true } else { false } }
        }
    }
}

/// A step in one line: a thought's first line, or a call's label, cut at
/// its first line break.
private func stepLabel(_ step: WorkStep) -> String {
    switch step {
    case let .thought(line, _): line.isEmpty ? "Thinking" : line
    case let .tool(tool):
        switch tool.label.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "": "Tool call"
        case let label:
            label.split(separator: "\n", maxSplits: 1).count > 1
                ? "\(label.prefix { $0 != "\n" })…" : label
        }
    }
}

/// Where a work line's parts go: its icon column, which the steps and
/// details under it line up with, and the gap after it.
private enum WorkLayout {
    /// At the default text size; it grows with the text.
    static let iconColumn: CGFloat = 22
    static let gap: CGFloat = 8
}

/// A work row's or a step's line: an icon column, so labels line up, the
/// label, facts that never truncate, and a chevron when it opens.
private struct WorkLine<Icon: View, Label: View, Facts: View>: View {
    @ScaledMetric(relativeTo: .subheadline) private var iconColumn = WorkLayout.iconColumn

    /// Whether what it opens shows; nil when it opens nothing.
    let open: Bool?
    @ViewBuilder let icon: Icon
    @ViewBuilder let label: Label
    @ViewBuilder var facts: Facts

    var body: some View {
        HStack(spacing: WorkLayout.gap) {
            icon
                .frame(width: iconColumn)
            label
                .lineLimit(1)
                .truncationMode(.tail)
            facts
                .fixedSize()
            if let open { Chevron(open: open) }
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(minHeight: touchTarget)
        .contentShape(.rect)
    }
}

extension WorkLine where Facts == EmptyView {
    init(open: Bool?, @ViewBuilder icon: () -> Icon, @ViewBuilder label: () -> Label) {
        self.init(open: open, icon: icon, label: label, facts: { EmptyView() })
    }
}

private struct Chevron: View {
    let open: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .rotationEffect(.degrees(open ? 90 : 0))
            .foregroundStyle(.tertiary)
    }
}

/// The facts short enough for a step's line: lines added and removed, and
/// a short result such as `78 lines`.
private struct LineFacts: View {
    let facts: [ToolFact]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(facts, id: \.self) { fact in
                switch fact {
                case let .changed(added, removed):
                    HStack(spacing: 4) {
                        if added > 0 { Text("+\(added)").foregroundStyle(Color.rhoSuccess) }
                        if removed > 0 { Text("−\(removed)").foregroundStyle(Color.rhoDanger) }
                    }
                    .monospacedDigit()
                case let .stat(stat): Text(stat)
                case .note, .error: EmptyView()
                }
            }
        }
    }
}

/// What a step opens to: a thought's whole text, or a call's command,
/// notes, output and diffs.
private struct StepDetails: View {
    let step: WorkStep

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch step {
            case let .thought(_, text):
                Markdown(text: text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case let .tool(tool):
                if tool.kind == .execute {
                    Text(tool.label)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
                ForEach(tool.facts, id: \.self) { fact in
                    switch fact {
                    case let .note(note): Text(note).font(.footnote).foregroundStyle(.secondary)
                    case let .error(error): Text(error).font(.footnote).foregroundStyle(Color.rhoDanger)
                    case .changed, .stat: EmptyView()
                    }
                }
                ToolBodyView(content: tool.body)
                ForEach(tool.diffs, id: \.self) { PatchView(diff: $0) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ToolBodyView: View {
    let content: ToolBody

    var body: some View {
        switch content {
        case .none: EmptyView()
        case let .text(text): Output { Text(text) }
        case let .code(_, text): Output { Text(text) }
        case let .markdown(text): Markdown(text: text).font(.subheadline)
        case let .search(lines):
            Output {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines, id: \.self) { line in
                        switch line {
                        case let .file(path): Text(path).fontWeight(.semibold).foregroundStyle(.primary)
                        case let .hit(number, text):
                            Text("\(Text("\(number)").foregroundStyle(.tertiary))  \(text)")
                        case let .note(note): Text(note).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }
}

/// A patch, its added and removed lines marked.
private struct PatchView: View {
    let diff: FileDiff

    var body: some View {
        Output {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(diff.patch.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : String(line))
                        .foregroundStyle(color(line))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(background(line))
                }
            }
        }
    }

    private func color(_ line: Substring) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff ") { return .secondary }
        if line.hasPrefix("@@") { return .secondary }
        if line.hasPrefix("+") { return .rhoSuccess }
        if line.hasPrefix("-") { return .rhoDanger }
        return .primary
    }

    private func background(_ line: Substring) -> Color {
        if line.hasPrefix("+"), !line.hasPrefix("+++") { return Color.rhoSuccess.opacity(0.12) }
        if line.hasPrefix("-"), !line.hasPrefix("---") { return Color.rhoDanger.opacity(0.12) }
        return .clear
    }
}

/// Monospaced output in a box that scrolls sideways.
private struct Output<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal) {
            content
                .font(.footnote.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(10)
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: 10))
    }
}

/// What a kind of action looks like, as the desktop's icons say it.
private struct LeadIcon: View {
    let lead: WorkLead

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch lead {
        case .sessions: "bubble.left.and.bubble.right"
        case .tool(.read): "eye"
        case .tool(.edit): "square.and.pencil"
        case .tool(.search): "magnifyingglass"
        case .tool(.execute): "terminal"
        case .tool(.think): "brain"
        case .tool(.fetch): "globe"
        case .tool(.other): "wrench.and.screwdriver"
        }
    }
}

/// The icon of a call that ended badly: failed, or stopped by a cancel.
private struct EndedIcon: View {
    let status: ToolState

    init?(status: ToolState) {
        guard status == .failed || status == .cancelled else { return nil }
        self.status = status
    }

    var body: some View {
        if status == .failed {
            Image(systemName: "xmark.circle").foregroundStyle(Color.rhoDanger).accessibilityLabel("Failed")
        } else {
            Image(systemName: "nosign").foregroundStyle(Color.rhoNeedsYou).accessibilityLabel("Cancelled")
        }
    }
}

private extension ToolBody {
    var isSome: Bool { if case .none = self { false } else { true } }
}

/// How long a running turn has run, in whole seconds: "38s", "1m 20s".
private func runningTime(_ duration: Duration) -> String {
    let seconds = duration.components.seconds
    return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
}

/// How long a finished turn took: tenths under 10 s ("4.3s"), else as
/// `runningTime` says it.
private func tookTime(_ duration: Duration) -> String {
    if duration < .seconds(10) {
        return duration.formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 1)))
    }
    return runningTime(duration + .milliseconds(500))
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

/// Markdown as the transcript shows it: inline styles, and fenced code as
/// a block that scrolls sideways. Interim until M5 picks a renderer.
struct Markdown: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case let .prose(prose):
                    Text(Self.inline(prose))
                        .textSelection(.enabled)
                case let .code(code):
                    ScrollView(.horizontal) {
                        Text(code)
                            .font(.subheadline.monospaced())
                            .padding(12)
                    }
                    .background(.fill.quaternary, in: .rect(cornerRadius: 10))
                }
            }
        }
    }

    enum Block { case prose(String), code(String) }

    static func blocks(_ text: String) -> [Block] {
        text.components(separatedBy: "```").enumerated().compactMap { index, part in
            if index.isMultiple(of: 2) {
                let prose = part.trimmingCharacters(in: .whitespacesAndNewlines)
                return prose.isEmpty ? nil : .prose(prose)
            }
            // The fence's first line names the language.
            let code = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            return .code(code.count > 1 ? String(code[1]).trimmingCharacters(in: .newlines) : part)
        }
    }

    static func inline(_ prose: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var text = (try? AttributedString(markdown: prose, options: options)) ?? AttributedString(prose)
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].font = .body.monospaced()
            text[run.range].backgroundColor = Color(uiColor: .tertiarySystemFill)
        }
        return text
    }
}
