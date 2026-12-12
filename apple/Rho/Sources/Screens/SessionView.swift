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
    @Environment(\.dismiss) private var dismiss
    @Bindable private var draft: SessionDraft
    private var attachments: ComposerAttachments { draft.attachments }
    @FocusState private var composing: Bool
    @State private var folds: Folds
    @State private var position: ScrollPosition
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
    private var timeline: SessionTimeline? { store.timelines[key] }
    private var machine: MachineSummary? { store.machine(key.machine) }
    /// The request the card shows: the first waiting on a person.
    private var asking: InputPrompt? { timeline?.inputs.first(where: \.forPerson) }
    private var connected: Bool { machine?.state.isConnected ?? false }
    /// Why the session's runtime takes no attachments, once it has said.
    private var attachRefused: String? { store.attachmentsRefused(for: key) }
    /// Whether the session was deleted while it showed: nothing goes to it.
    private var deleted: Bool { store.detached[key] == .deleted }

    var body: some View {
        ScrollView {
            // Not lazy: a lazy stack guesses the heights of rows it hasn't
            // built, so it opened short of the bottom at large text sizes.
            // A lazy stack for long sessions is a follow-up, unmeasured yet.
            VStack(alignment: .leading, spacing: layout[Space.group]) {
                if let timeline {
                    TranscriptView(timeline: timeline, machine: key.machine, folds: $folds, clock: store.clock)
                        .environment(\.pictureSource, PictureSource(pictures: store.pictures, session: key))
                }
            }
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
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.maxY >= geometry.contentSize.height - layout[TranscriptLayout.bottomFollowTolerance]
        } action: { _, bottom in
            atBottom = bottom
        }
        // Streamed rows, and the whole timeline after a reattach, follow
        // the bottom while it shows: rows added, or the last one growing.
        .onChange(of: timeline?.rows.count) { followBottom() }
        .onChange(of: timeline?.rows.last) { followBottom() }
        // The keyboard or a card shrinks the view from below: the newest
        // rows stay in view above it.
        .onScrollGeometryChange(for: CGFloat.self, of: \.contentInsets.bottom) { old, new in
            if opensAtBottom, new > old { position.scrollTo(edge: .bottom) }
        }
        .scrollDismissesKeyboard(.interactively)
        // Interactive dismissal can put the keyboard away without clearing
        // the composer's focus. Keep the focus with the drag that did it.
        .simultaneousGesture(DragGesture().onEnded { drag in
            if composing, drag.translation.height > Control.hitArea.points { composing = false }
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
        // Not `safeAreaBar`: in a `safeAreaBar` (iOS 26.5), a field the
        // user taps never sets `composing`, so the card showed over the
        // keyboard and nothing could put the keyboard away for it.
        .safeAreaInset(edge: .bottom) {
            VStack {
                if personWrites, let input = asking, !composing {
                    InputCard(key: key, input: input, state: card(input), headerHeight: height * CardLayout.headerHeightShare)
                    // A fresh card for each request: focus doesn't carry to
                    // the next.
                    .id(input)
                }
                if let problem = draft.problem {
                    ProblemLabel(problem)
                        .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
                        .padding(.horizontal)
                        .glassEffect(.regular, in: .rect(cornerRadius: Radius.card.points))
                }
                composerArea
            }
            .padding([.horizontal, .bottom])
            .padding(.top, layout[Space.paneInset])
        }
        .fullScreenCover(item: Bindable(store.pictures).viewing) { viewing in
            PictureViewer(viewing: viewing, pictures: store.pictures)
        }
        .navigationTitle(row?.title ?? "Untitled")
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        // Liquid Glass leaves the bar clear, while a subtitle makes it
        // taller than the soft edge alone separates. Use the system bar
        // material, not an overlay over the transcript.
        .toolbarBackground(.bar, for: .navigationBar)
        // The whole screen's, the composer's bar's too, so the card
        // doesn't size itself.
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        .toolbar {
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
            let others = store.needsYou(except: key)
            if others > 0 {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        HStack(spacing: layout[Space.part]) {
                            Image(systemName: "exclamationmark.circle.fill")
                            Text("\(others)").monospacedDigit()
                        }
                        .foregroundStyle(Color.rhoWarning)
                        .fontWeight(.semibold)
                    }
                    .accessibilityLabel("\(others) other sessions need you")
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
        let open = connected && !deleted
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

    private func followBottom() {
        if atBottom { position.scrollTo(edge: .bottom) }
    }

    /// Sends the draft, which stays until its turn began or the steer was
    /// taken, and stays with what went wrong if it wasn't. A prompt still
    /// waiting to go again is given up once the screen leaves the stack
    /// (`Store.send`).
    private func send() {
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
                    to: key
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
        draft.problem = nil
        Task {
            do {
                try await store.stop(key)
            } catch {
                draft.problem = store.words(of: error)
            }
        }
    }
}
