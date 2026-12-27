import RhoMobileCore
import SwiftUI

extension FocusedValues {
    @Entry var sessionComposerFocus: FocusState<Bool>.Binding?
}

/// A shifted navigation destination can be rebuilt while its session is
/// still open. Its draft, including an in-flight send, belongs to that
/// session until its last screen leaves the stack.
@MainActor @Observable
final class SessionDraft {
    var text: String
    let attachments: ComposerAttachments
    var sending: Bool
    var problem: String?

    init(seed: Seed) {
        text = seed.draft
        attachments = ComposerAttachments(items: seed.attachments, problem: seed.attachmentProblem)
        sending = seed.sending
        problem = seed.problem
    }
}

/// One session: its transcript as it streams, what it asks you, and the
/// composer, which sends a prompt, steers a running turn, or stops it. The
/// session is followed while the screen is in the navigation stack
/// (`AppRoot`), shown or under another.
struct SessionView: View {
    let key: SessionKey
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var draft: SessionDraft
    private var attachments: ComposerAttachments { draft.attachments }
    @FocusState private var composing: Bool
    /// The field of a surface being typed in, if one is.
    @FocusedValue(\.surfaceFieldFocus) private var surfaceField
    @State private var folds: Folds
    @State private var position: ScrollPosition
    @State private var scrolling = false
    @State private var reading: Reading?
    @State private var restoring: Reading?
    /// Non-rendering scroll bookkeeping kept off `@State` so geometry updates
    /// during scrolling and streaming don't re-evaluate `SessionView.body`.
    @State private var scrollState = ScrollState()

    private final class ScrollState {
        var pulledEarlier = false
        var scrollY: CGFloat = 0
        var markerY: CGFloat = 0
        var hasScrolled = false
    }

    private struct Reading {
        let key: UInt64
        var entry: TranscriptMarker.Target
        var y: CGFloat
        let first: UInt32
        var turnEnded = false
    }
    @State private var bottomVisible = false
    /// Whether the newest rows show, so rows that stream in keep them in
    /// view; scrolled up, the transcript stays put.
    @State private var atBottom: Bool
    /// Each open request's card: kept here, it outlasts the card while
    /// the keyboard hides it. By the whole request, not its id: after the
    /// daemon loads the session again, another request may take the id
    /// (`InputPrompt.id`).
    @State private var cards: [InputPrompt: CardState]
    /// The screen's height, for the card's: its header scrolls past a
    /// quarter of it.
    @State private var height: CGFloat = .infinity
    @ScaledLayout private var layout
    @Environment(\.dynamicTypeSize) private var size
    /// What the screen opens with, once: the keyboard up.
    private let focusComposer: Bool
    /// Where its transcript opens, once.
    private let opensAtBottom: Bool
    /// Its opening scroll offset when it doesn't open at the bottom.
    private let transcriptY: CGFloat?

    init(key: SessionKey, draft: SessionDraft, seed: Seed) {
        self.key = key
        self.draft = draft
        _folds = State(initialValue: seed.folds)
        _cards = State(initialValue: seed.cards)
        _position = State(initialValue: seed.transcriptY.map { ScrollPosition(y: $0) } ?? ScrollPosition(edge: .bottom))
        _atBottom = State(initialValue: seed.transcriptY == nil)
        focusComposer = seed.focusComposer
        opensAtBottom = seed.transcriptY == nil
        transcriptY = seed.transcriptY
    }

    private var row: ListRow? { store.row(key) }
    /// Nil until the client attached it.
    private var timeline: LoadedTimeline? { store.timelines[key] }
    private var machine: MachineSummary? { store.machine(key.machine) }
    /// The request the card shows: the first waiting on a person.
    private var asking: InputPrompt? { timeline?.inputs.first(where: \.forPerson) }
    private var activeRequest: InputPrompt? { writable && personWrites ? asking : nil }
    private var connected: Bool { machine?.state.isConnected ?? false }
    /// Why the session's runtime takes no attachments, once it has said.
    private var attachRefused: String? { store.attachmentsRefused(for: key) }
    private var writable: Bool { store.write(for: key) != nil }

    var body: some View {
        let title = row?.title ?? "Untitled"
        ScrollView {
            // The lazy stack is the scroll view's child so off-screen
            // transcript rows, including a long message's Markdown blocks,
            // stay unbuilt.
            transcript
                .environment(\.pictureSource, PictureSource(pictures: store.pictures, session: key))
                .coordinateSpace(name: "transcript")
                .padding(.horizontal)
                .padding(.vertical, layout[Space.paneInset])
        }
        // Opens at the newest rows, once they're laid out: the anchor alone
        // stops short at large text sizes. A fold the user opens grows
        // downward.
        .defaultScrollAnchor(opensAtBottom ? .bottom : .top, for: .initialOffset)
        .scrollPosition($position)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .task {
            if let transcriptY { position.scrollTo(y: transcriptY) } else { position.scrollTo(edge: .bottom) }
        }
        // Don't chase streamed rows under a drag. Only the reader's final
        // position decides whether to resume following, not a keyboard resize.
        .onScrollPhaseChange { _, new, context in
            if new == .interacting {
                scrolling = true
                scrollState.hasScrolled = true
                restoring = nil
                scrollState.pulledEarlier = false
            } else if new == .idle, scrolling {
                let geometry = context.geometry
                atBottom = showsBottom(geometry)
                scrolling = false
                let y = geometry.contentOffset.y + geometry.contentInsets.top
                if case let .joined(page) = store.history[key], reading?.key == page {
                    finishPage(page, offset: max(0, y))
                } else if y <= Control.hitArea.points, scrollState.pulledEarlier, store.history[key] != .failed {
                    requestHistory()
                }
            }
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            if scrolling, y < scrollState.scrollY { scrollState.pulledEarlier = true }
            scrollState.scrollY = max(0, y)
        }
        .onChange(of: store.history[key]) { _, phase in
            switch phase {
            case let .joined(page):
                if !scrolling { finishPage(page, offset: scrollState.scrollY) }
            case .rewind:
                folds = Folds()
                reading = nil
                restoring = nil
            case .failed, .moved, nil:
                reading = nil
                restoring = nil
            case .loading: break
            }
        }
        .onScrollGeometryChange(for: Bool.self) { showsBottom($0) } action: { _, visible in
            bottomVisible = visible
            // A finished turn folds automatically and can reveal the end again.
            if visible, !scrolling, reading == nil, opensAtBottom || scrollState.hasScrolled {
                if restoring == nil || restoring?.turnEnded == true {
                    restoring = nil
                    atBottom = true
                }
            }
        }
        .onChange(of: running) { wasRunning, isRunning in
            guard wasRunning, !isRunning, restoring != nil, !scrolling else { return }
            if bottomVisible {
                restoring = nil
                atBottom = true
            } else {
                restoring?.turnEnded = true
            }
        }
        .onScrollGeometryChange(for: CGFloat.self, of: \.contentInsets.bottom) { old, new in
            if new > old { followBottom() }
        }
        // Images, Markdown, lazy rows, and growing/folding rows can still
        // change height after the first paint. Follow only while the reader
        // is at the bottom, and not while a history page is holding its place.
        .onScrollGeometryChange(for: CGFloat.self, of: \.contentSize.height) { old, new in
            if new != old { followBottom() }
        }
        // Streamed rows, and the whole timeline after a reattach, follow
        // the bottom while it shows.
        .onChange(of: timeline?.rows.count) { followBottom() }
        .scrollDismissesKeyboard(.interactively)
        // Interactive dismissal can put the keyboard away without clearing
        // the focus. Keep the focus with the drag that did it.
        .simultaneousGesture(DragGesture().onEnded { drag in
            guard drag.translation.height > Control.hitArea.points else { return }
            if composing { composing = false }
            surfaceField?.wrappedValue = false
        })
        .overlay {
            if timeline == nil, connected, store.detached[key] == nil {
                ProgressView()
            }
        }
        .safeAreaBar(edge: .top) {
            if let line = stateLine {
                line
                    .padding(.horizontal)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal)
            }
        }
        .safeAreaInset(edge: .top, spacing: Space.joined.points) {
            if size.isAccessibilitySize {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    // The navigation bar already exposes the full title, even
                    // when its principal item has no room for the subtitle.
                    .accessibilityLabel(subtitle)
                    .accessibilityHidden(subtitle.isEmpty)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, layout[Space.part])
                    .background(.bar)
                    .overlay(alignment: .bottom) { Divider() }
            }
        }
        // Not `safeAreaBar`: in a `safeAreaBar` (iOS 26.5), a field the
        // user taps never sets `composing`, so the card showed over the
        // keyboard and nothing could put the keyboard away for it.
        .safeAreaInset(edge: .bottom) {
            VStack {
                if let input = activeRequest {
                    if composing {
                        Button("Review request", systemImage: "exclamationmark.circle") { composing = false }
                            .buttonStyle(.glass)
                            .controlSize(.large)
                    } else {
                        InputCard(key: key, input: input, state: card(input), headerHeight: height * CardLayout.headerHeightShare)
                            .id(input)
                            .transition(AnyTransition.asymmetric(
                                insertion: reduceMotion ? .identity : .opacity.animation(.smooth),
                                removal: .identity
                            ))
                    }
                }
                if let problem = draft.problem {
                    ProblemLabel(problem)
                        .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                        .padding(.horizontal)
                        .glassEffect(.regular, in: .rect(cornerRadius: Radius.card.points))
                }
                composerArea
            }
            .overlay(alignment: .top) {
                if !bottomVisible, !atBottom, timeline != nil {
                    Button("Jump to latest", systemImage: "arrow.down") {
                        // Keep an in-flight page's marker in case the reader scrolls back before it joins.
                        restoring = nil
                        atBottom = true
                        position.scrollTo(edge: .bottom)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .fixedSize()
                    .padding(.bottom, layout[Space.sibling])
                    .frame(height: Space.joined.points, alignment: .bottom)
                }
            }
            .padding([.horizontal, .bottom])
            .padding(.top, layout[Space.paneInset])
        }
        .fullScreenCover(item: Bindable(store.pictures).viewing) { viewing in
            PictureViewer(viewing: viewing, pictures: store.pictures)
        }
        .navigationTitle(title)
        .navigationSubtitle(size.isAccessibilitySize ? "" : subtitle)
        .navigationBarTitleDisplayMode(.inline)
        // Liquid Glass leaves the bar clear, while a subtitle makes it
        // taller than the soft edge alone separates. Use the system bar
        // material, not an overlay over the transcript.
        .toolbarBackground(.bar, for: .navigationBar)
        // The whole screen's, the composer's bar's too, so the card
        // doesn't size itself.
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        .toolbar {
            // Keep the navigation title for the stack. At large text sizes
            // its visible heading sits below the controls, not between them.
            if size.isAccessibilitySize {
                ToolbarItem(placement: .principal) {
                    ViewThatFits(in: .horizontal) {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text("")
                    }
                    .accessibilityHidden(true)
                }
            }
            // As the desktop offers its Agents tab: for a lead, or a
            // session that started others.
            if let agents = store.agents[key] {
                ToolbarItem(placement: .topBarTrailing) {
                    AgentsButton(key: key, count: agents.count)
                }
            }
            if let row, !row.moves.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        MoveMenu(moves: row.moves) { step in
                            store.move(key, to: step)
                        }
                    }
                }
            }
        }
        .onAppear {
            // Focus can't start set; this is the mockups' keyboard.
            if focusComposer { composing = true }
        }
        .onChange(of: draft.text) { draft.problem = nil }
        .onChange(of: attachRefused) { _, refused in
            if let refused { attachments.refuseAll(because: refused) }
        }
        .onChange(of: asking) { putKeyboardAway() }
        // A closed request's state goes with it, a typed secret's too.
        .onChange(of: timeline?.inputs) { _, open in
            cards = cards.filter { open?.contains($0.key) == true }
        }
    }

    /// Why the session doesn't follow along: its machine isn't connected,
    /// or the session stopped being followed.
    private var stateLine: MachineStateLine? {
        if let machine, !machine.state.isConnected {
            return MachineStateLine(machine: machine)
        }
        return switch store.detached[key] {
        case .deleted: MachineStateLine(label: "Deleted", failed: true)
        case let .failed(message): MachineStateLine(label: "Can't follow", line: message, failed: true)
        case nil: nil
        }
    }

    private var subtitle: String {
        guard let row else { return "" }
        let label = store.machines.count > 1 ? machine?.label : nil
        return (row.projects + [label].compactMap(\.self)).joined(separator: " · ")
    }

    /// Who writes the session, as the core last said; until its replay is
    /// in, the person, as every session but a subagent's is.
    private var writer: SessionWriter {
        timeline?.composing.writer ?? .person
    }

    /// Whether the person writes the session, so its questions can be
    /// answered here. An observed subagent's run takes no answer, as the
    /// desktop shows it no input card.
    private var personWrites: Bool {
        if case .person = writer { true } else { false }
    }

    /// The composer, or the line that takes its place while a subagent's
    /// run writes the session and after one rho can't continue.
    @ViewBuilder private var composerArea: some View {
        VStack(alignment: .leading, spacing: layout[Space.part]) {
            if let botFace = store.botFace(for: key), timeline?.botChat != nil {
                BotActivityLine(
                    face: botFace,
                    activity: timeline?.botChat?.activity,
                    frozenClock: store.clock
                )
            }
            if let composing = timeline?.composing {
                switch composing.writer {
                case .person, .ended(continuable: true):
                    composer
                case .run, .ended(continuable: false):
                    SubagentStatusLine(composing: composing)
                }
            } else {
                composer
            }
        }
    }

    private var composer: some View {
        Composer(
            hint: composerHint,
            text: $draft.text,
            focus: $composing,
            attachments: attachments,
            attachRefused: attachRefused,
            attachDisabled: running && (!connected || machine?.steersWithAttachments == false),
            action: composerAction
        )
        .focusedValue(\.sessionComposerFocus, $composing)
    }

    private var running: Bool {
        timeline?.state.runningTurn != nil
    }

    /// The empty box's text: who a follow-up goes to once a subagent's run
    /// ended, else Send or Steer as before.
    private var composerHint: String {
        if case .ended(continuable: true) = writer, let composing = timeline?.composing {
            return composing.followUpHint
        }
        return running ? "Steer" : "Ask Rho to do something"
    }

    /// The composer's one action: Send before a turn, Stop while one runs
    /// and the draft is empty or can't steer, Steer once the draft can.
    private var composerAction: ComposerAction {
        let running = timeline?.state.runningTurn != nil
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let open = connected && writable
        let attaching = attachments.loading > 0
        let content = !text.isEmpty || !attachments.items.isEmpty
        let steerTakesThem = attachments.items.isEmpty || machine?.steersWithAttachments == true
        if draft.sending { return .busy("Sending") }
        if running {
            if attaching || (content && steerTakesThem) {
                return .steer(.init(enabled: open && !attaching, run: send))
            }
            return .stop(.init(enabled: open, run: stop))
        }
        return .send(.init(enabled: content && open && !attaching, run: send))
    }

    /// The card of `input`, while it is open: an answer that fails after
    /// the request closed keeps nothing for a request that takes its id.
    private func card(_ input: InputPrompt) -> Binding<CardState> {
        Binding { cards[input] ?? CardState() } set: { card in
            if timeline?.inputs.contains(input) == true { cards[input] = card }
        }
    }

    /// While a request waits, puts away a keyboard up for nothing typed,
    /// so the request's card shows.
    private func putKeyboardAway() {
        if asking != nil, draft.text.isEmpty { composing = false }
    }

    @ViewBuilder private var transcript: some View {
        if let timeline {
            TranscriptView(
                timeline: timeline, session: key, folds: transcriptFolds, clock: store.clock,
                showingInput: activeRequest != nil && !composing,
                opensAtBottom: opensAtBottom,
                marker: TranscriptMarker(
                    target: marker(in: timeline), page: timeline.earlier,
                    retained: restoring?.entry, restoration: restoring?.key, measure: measure
                )
            ) {
                if timeline.earlier != nil {
                    historyButton
                        .padding(.bottom, layout[Space.group])
                }
            }
        }
    }

    private var historyButton: some View {
        let loading = store.history[key] == .loading
        let failed = store.history[key] == .failed
        let moved = store.history[key] == .moved
        let title = moved ? "History changed" : "Earlier messages"
        let label = failed ? "Retry loading earlier messages" : title
        return Button(action: requestHistory) {
            ZStack {
                Text(title).opacity(loading || failed ? 0 : 1)
                if loading { ProgressView() }
                if failed { Text("Retry") }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: Control.hitArea.points)
            .contentShape(.rect)
        }
        .accessibilityLabel(loading ? "Loading earlier messages" : label)
        .disabled(loading || moved || !connected || store.detached[key] != nil)
    }

    private func marker(in timeline: LoadedTimeline) -> TranscriptMarker.Target? {
        guard timeline.earlier != nil else { return nil }
        // A bot chat draws its own rows. The marker has to land on one of
        // those, not on a work row the plain chat leaves out.
        if let chat = timeline.botChat {
            return chat.rows.first.map { .row($0.entry) }
        }
        for (index, row) in timeline.rows.enumerated() {
            switch row {
            case .surface, .wake(_, _, true): continue
            case let .work(run) where run.steps.count == 1 || folds[.row(run.entry)]:
                return .step(run.entry)
            case .work:
                // A merged summary may wrap differently. Prefer the reply
                // immediately below it when the steps aren't visible.
                if let reply = timeline.rows.dropFirst(index + 1).first, case .agent = reply {
                    return .row(reply.entry)
                }
                return .row(row.entry)
            default: return .row(row.entry)
            }
        }
        return nil
    }

    private func requestHistory() {
        guard connected, store.detached[key] == nil, store.history[key] != .loading, store.history[key] != .moved,
              let timeline, let page = timeline.earlier else { return }
        restoring = nil
        if let entry = marker(in: timeline), let first = timeline.rows.first {
            reading = Reading(key: page, entry: entry, y: scrollState.markerY, first: first.entry)
        }
        atBottom = false
        store.loadEarlier(key)
    }

    // Markdown above the marker can take several layouts to reach its final
    // height. Hold the same viewport coordinate until the reader moves on.
    private func measure(_ y: CGFloat, page: UInt64?, restoration: UInt64?) {
        guard page == timeline?.earlier else { return }
        guard let restoration else {
            scrollState.markerY = y
            if reading?.key == page, let timeline, let entry = marker(in: timeline) {
                reading?.entry = entry
                reading?.y = y
            }
            return
        }
        guard let restoring, restoring.key == restoration, !atBottom, !scrolling else { return }
        position.scrollTo(y: max(0, y - restoring.y))
    }

    private func finishPage(_ page: UInt64, offset: CGFloat) {
        guard var reading, reading.key == page, let timeline else { return }
        self.reading = nil
        guard let first = timeline.rows.first, first.entry < reading.first else { return }
        // Work visible as a preamble may now sit inside a finished turn.
        guard let ix = timeline.rows.lastIndex(where: { $0.entry <= reading.first }) else { return }
        let row = timeline.rows[ix]
        if row.entry != reading.first, reading.entry == .step(reading.first) {
            folds[.row(row.entry)] = true
        }
        if let turn = timeline.turns.first(where: { $0.working?.indices.contains(ix) == true }) {
            folds[timeline.fold(of: turn)] = true
        }
        if reading.entry == .row(reading.first) { reading.entry = .row(row.entry) }
        guard !atBottom else { return }
        reading.y -= offset
        restoring = reading
    }

    private func showsBottom(_ geometry: ScrollGeometry) -> Bool {
        let bottom = geometry.contentOffset.y + geometry.containerSize.height - geometry.contentInsets.bottom
        return bottom >= geometry.contentSize.height - layout[TranscriptLayout.bottomFollowTolerance]
    }

    // Opening a fold can move the newest row out of view without a drag.
    // Let it grow downward, then follow only if the bottom is still visible.
    private var transcriptFolds: Binding<Folds> {
        Binding { folds } set: { next, transaction in
            var change = transaction
            restoring = nil
            if !next.open.isSubset(of: folds.open) { atBottom = false }
            change.addAnimationCompletion(criteria: .removed) {
                if folds == next, !scrolling, bottomVisible { atBottom = true }
            }
            withTransaction(change) { folds = next }
        }
    }

    // Not under a surface's field: its keyboard, and rows below it, would
    // scroll it away as the person types.
    private func followBottom() {
        if !scrolling, atBottom, surfaceField == nil, restoring == nil { position.scrollTo(edge: .bottom) }
    }

    /// Sends the draft, which stays until its turn began or the steer was
    /// taken, and stays with what went wrong if it wasn't. A prompt still
    /// waiting to go again is given up once the screen leaves the stack
    /// (`Store.send`).
    private func send() {
        guard let action = store.write(for: key) else { return }
        let sent = draft.text
        let sentAttachments = attachments.items
        let followingUp = if case .ended(continuable: true) = writer { true } else { false }
        draft.sending = true
        draft.problem = nil
        Task {
            defer { draft.sending = false }
            guard store.isCurrent(draft, for: key) else { return }
            do {
                try await store.send(
                    sent.trimmingCharacters(in: .whitespacesAndNewlines),
                    attachments: sentAttachments.map(\.outgoing),
                    to: action
                )
                // Unless either was changed meanwhile.
                if draft.text == sent {
                    draft.text = ""
                    putKeyboardAway()
                }
                attachments.removeSent(sentAttachments)
            } catch let error as ClientError {
                // A follow-up the daemon refused as busy is kept in the
                // box, as on the desktop; the status line says why.
                if case .Busy = error, followingUp {
                    draft.problem = nil
                } else {
                    draft.problem = store.words(of: error)
                }
            } catch {
                draft.problem = store.words(of: error)
            }
        }
    }

    private func stop() {
        guard let action = store.write(for: key) else { return }
        draft.problem = nil
        Task {
            do {
                try await store.stop(action)
            } catch {
                draft.problem = store.words(of: error)
            }
        }
    }
}
