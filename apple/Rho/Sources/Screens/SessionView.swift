import RhoMobileCore
import SwiftUI

/// One session: its transcript as it streams, what it asks you, and the
/// composer, which sends a prompt, steers a running turn, or stops it. The
/// session is followed while the screen is in the navigation stack
/// (`AppRoot`), shown or under another.
struct SessionView: View {
    let key: SessionKey
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @FocusState private var composing: Bool
    @State private var folds: Folds
    @State private var position = ScrollPosition(edge: .bottom)
    /// Whether the newest rows show, so rows that stream in keep them in
    /// view; scrolled up, the transcript stays put.
    @State private var atBottom = true
    /// Whether the draft is on its way, until its turn began or the steer
    /// was taken.
    @State private var sending: Bool
    /// Why the last send or stop failed, in rho's words, until the next.
    @State private var problem: String?
    /// Each open request's card: kept here, it outlasts the card while
    /// the keyboard hides it. By the whole request, not its id: after the
    /// daemon loads the session again, another request may take the id
    /// (`InputPrompt.id`).
    @State private var cards: [InputPrompt: CardState]
    /// The screen's height, for the card's: its header scrolls past a
    /// quarter of it.
    @State private var height: CGFloat = .infinity
    /// What the screen opens with, once: the keyboard up.
    private let focusComposer: Bool

    init(key: SessionKey, seed: Seed = Seed()) {
        self.key = key
        _draft = State(initialValue: seed.draft)
        _folds = State(initialValue: seed.folds)
        _sending = State(initialValue: seed.sending)
        _problem = State(initialValue: seed.problem)
        _cards = State(initialValue: seed.cards)
        focusComposer = seed.focusComposer
    }

    private var row: ListRow? { store.row(key) }
    /// Nil until the client attached it.
    private var timeline: SessionTimeline? { store.timelines[key] }
    private var machine: MachineSummary? { store.machine(key.machine) }
    /// The request the card shows: the first waiting on a person.
    private var asking: InputPrompt? { timeline?.inputs.first(where: \.forPerson) }
    private var connected: Bool { machine?.state.isConnected ?? false }
    /// Whether the session was deleted while it showed: nothing goes to it.
    private var deleted: Bool { store.detached[key] == .deleted }

    var body: some View {
        ScrollView {
            // Not lazy: a lazy stack guesses the heights of rows it hasn't
            // built, so it opened short of the bottom at large text sizes.
            // A lazy stack for long sessions is a follow-up, unmeasured yet.
            VStack(alignment: .leading, spacing: 12) {
                if let timeline {
                    TranscriptView(timeline: timeline, folds: $folds, clock: store.clock)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        // Opens at the newest rows, once they're laid out: the anchor alone
        // stops short at large text sizes. A fold the user opens grows
        // downward.
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .scrollPosition($position)
        .task { position.scrollTo(edge: .bottom) }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.maxY >= geometry.contentSize.height - 32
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
            if new > old { position.scrollTo(edge: .bottom) }
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if timeline == nil, connected, store.detached[key] == nil {
                ProgressView()
            }
        }
        .safeAreaBar(edge: .top) {
            if let line = stateLine {
                line
                    .padding(.horizontal, 16)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal)
            }
        }
        // Not `safeAreaBar`: in a `safeAreaBar` (iOS 26.5), a field the
        // user taps never sets `composing`, so the card showed over the
        // keyboard and nothing could put the keyboard away for it.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let input = asking, !composing {
                    InputCard(key: key, input: input, state: card(input), headerHeight: height / 4)
                    // A fresh card for each request: focus doesn't carry to
                    // the next.
                    .id(input)
                }
                if let problem {
                    ProblemLabel(problem)
                        .frame(maxWidth: .infinity, minHeight: touchTarget, alignment: .leading)
                        .padding(.horizontal, 16)
                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                }
                composer
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .navigationTitle(row?.title ?? "Untitled")
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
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
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.circle.fill")
                            Text("\(others)").monospacedDigit()
                        }
                        .foregroundStyle(Color.rhoNeedsYou)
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
        .onChange(of: draft) { problem = nil }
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

    private var composer: some View {
        let running = timeline?.state.runningTurn != nil
        let hint = running ? "Steer" : "Ask Rho to do something"
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .bottom, spacing: 8) {
            WrappingField(hint: hint, text: $draft, lines: 1 ... 6, focus: $composing, identifier: "Composer")
                .padding(.leading, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: fieldHeight, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture { composing = true }
            if running {
                Button("Stop", systemImage: "stop.fill", action: stop)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .tint(Color.rhoDanger)
                    .disabled(!connected || deleted)
            }
            if sending {
                ProgressView()
                    .frame(width: touchTarget, height: touchTarget)
                    .accessibilityLabel("Sending")
            } else if !draft.isEmpty || !running {
                Button(running ? "Steer" : "Send", systemImage: "arrow.up", action: send)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .disabled(text.isEmpty || !connected || deleted)
            }
        }
        .controlSize(.large)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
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
        if asking != nil, draft.isEmpty { composing = false }
    }

    private func followBottom() {
        if atBottom { position.scrollTo(edge: .bottom) }
    }

    /// Sends the draft, which stays until its turn began or the steer was
    /// taken, and stays with what went wrong if it wasn't. A prompt still
    /// waiting to go again is given up once the screen leaves the stack
    /// (`Store.send`).
    private func send() {
        let sent = draft
        sending = true
        problem = nil
        Task {
            defer { sending = false }
            do {
                try await store.send(sent.trimmingCharacters(in: .whitespacesAndNewlines), to: key)
                // Unless it was changed meanwhile.
                if draft == sent {
                    draft = ""
                    putKeyboardAway()
                }
            } catch {
                problem = store.words(of: error)
            }
        }
    }

    private func stop() {
        problem = nil
        Task {
            do {
                try await store.stop(key)
            } catch {
                problem = store.words(of: error)
            }
        }
    }
}
