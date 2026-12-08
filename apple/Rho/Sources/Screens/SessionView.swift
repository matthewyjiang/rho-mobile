import RhoMobileCore
import SwiftUI

/// One session: its transcript as it streams, what it asks you, and the
/// composer, which sends a prompt, steers a running turn, or stops it. The
/// session is followed while the screen shows.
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
    @State private var sendTask: Task<Void, Never>?
    /// What the screen opens with, once: the keyboard up, and the first
    /// card's text and sheet.
    private let focusComposer: Bool
    private let card: CardSeed?

    init(key: SessionKey, seed: Seed = Seed()) {
        self.key = key
        _draft = State(initialValue: seed.draft)
        _folds = State(initialValue: seed.folds)
        _sending = State(initialValue: seed.sending)
        _problem = State(initialValue: seed.problem)
        focusComposer = seed.focusComposer
        card = seed.card
    }

    private var row: SessionRow? { store.row(key) }
    /// Nil until the client attached it.
    private var timeline: SessionTimeline? { store.timelines[key] }
    private var machine: MachineSummary? { store.machine(key.machine) }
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
                        .environment(\.pictureSource, PictureSource(pictures: store.pictures, session: key))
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
        .scrollEdgeEffectStyle(.hard, for: .top)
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
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 8) {
                if store.offersAnswers, let input = timeline?.inputs.first(where: \.forPerson), !composing {
                    let seed = card?.input == input.id ? card : nil
                    InputCard(
                        input: input, text: seed?.text ?? "", questionsOpen: seed?.questionsOpen ?? false,
                        reasonOpen: seed?.reasonOpen ?? false
                    ) { reply in
                        store.answer(key, input: input.id, reply)
                    }
                    // Each request is its own card: nothing typed for one
                    // carries to the next.
                    .id(input.id)
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Color.rhoDanger)
                        .frame(maxWidth: .infinity, minHeight: touchTarget, alignment: .leading)
                        .padding(.horizontal, 16)
                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                }
                composer
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .fullScreenCover(item: Bindable(store.pictures).viewing) { viewing in
            PictureViewer(viewing: viewing, pictures: store.pictures)
        }
        .navigationTitle(row?.title ?? "Untitled")
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
            store.watch(key)
            // Focus can't start set; this is the mockups' keyboard.
            if focusComposer { composing = true }
        }
        .onDisappear {
            sendTask?.cancel()
            store.unwatch(key)
        }
        .onChange(of: draft) { problem = nil }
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
        return [row.project, label].compactMap(\.self).joined(separator: " · ")
    }

    private var composer: some View {
        let running = timeline?.state.runningTurn != nil
        let hint = running ? "Steer" : "Ask Rho to do something"
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .bottom, spacing: 8) {
            // A vertical field's own hint stays on one line: at AX2, "Ask
            // Rho to do something" read "Ask Rho to do so…". This one wraps,
            // as typed text does, and the field grows to hold it.
            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    Text(hint)
                        .foregroundStyle(.placeholder)
                        .accessibilityHidden(true)
                }
                TextField(hint, text: $draft, prompt: Text(""), axis: .vertical)
                    .lineLimit(1 ... 6)
                    .focused($composing)
                    .accessibilityIdentifier("Composer")
            }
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

    private func followBottom() {
        if atBottom { position.scrollTo(edge: .bottom) }
    }

    /// Sends the draft, which stays until its turn began or the steer was
    /// taken, and stays with what went wrong if it wasn't. Leaving the
    /// screen gives up a prompt still waiting to go again.
    private func send() {
        let sent = draft
        sending = true
        problem = nil
        sendTask = Task {
            defer { sending = false }
            do {
                try await store.send(sent.trimmingCharacters(in: .whitespacesAndNewlines), to: key)
                // Unless it was changed meanwhile.
                if draft == sent { draft = "" }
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
