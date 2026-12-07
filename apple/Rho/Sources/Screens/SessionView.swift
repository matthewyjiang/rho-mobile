import RhoMobileCore
import SwiftUI

/// One session: its transcript as it streams, what it asks you, and the
/// composer, which sends a prompt, steers a running turn, or stops it.
struct SessionView: View {
    let key: SessionKey
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @FocusState private var composing: Bool
    @State private var folds: Folds
    @State private var position = ScrollPosition(edge: .bottom)
    /// What the screen opens with, once: the keyboard up, and the first
    /// card's text and sheet.
    private let focusComposer: Bool
    private let card: CardSeed?

    init(key: SessionKey, draft: String = "", focusComposer: Bool = false, card: CardSeed? = nil, folds: Folds = Folds()) {
        self.key = key
        _draft = State(initialValue: draft)
        _folds = State(initialValue: folds)
        self.focusComposer = focusComposer
        self.card = card
    }

    private var row: SessionRow? { store.row(key) }
    private var timeline: SessionTimeline {
        store.timelines[key] ?? .empty
    }
    private var machine: MachineSummary? { store.machine(key.machine) }
    private var connected: Bool { machine?.state.isConnected ?? false }

    var body: some View {
        ScrollView {
            // Not lazy: a lazy stack guesses the heights of rows it hasn't
            // built, so it opened short of the bottom at large text sizes. M5
            // revisits this for long sessions.
            VStack(alignment: .leading, spacing: 12) {
                TranscriptView(timeline: timeline, folds: $folds, times: store.turnTimes, now: store.now)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        // Opens at the newest rows, once they're laid out: the anchor alone
        // stops short at large text sizes. A fold the user opens grows
        // downward. M5 decides how streaming follows the bottom.
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .scrollPosition($position)
        .task { position.scrollTo(edge: .bottom) }
        // The keyboard or a card shrinks the view from below: the newest
        // rows stay in view above it. M5 does this, and follows streamed
        // rows, only while the bottom shows.
        .onScrollGeometryChange(for: CGFloat.self, of: \.contentInsets.bottom) { old, new in
            if new > old { position.scrollTo(edge: .bottom) }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectStyle(.hard, for: .top)
        .safeAreaBar(edge: .top) {
            if let machine, !machine.state.isConnected {
                MachineStateLine(machine: machine)
                    .padding(.horizontal, 16)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal)
            }
        }
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 8) {
                if let input = timeline.inputs.first(where: \.forPerson), !composing {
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
                composer
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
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
            // Focus can't start set; this is the mockups' keyboard.
            if focusComposer { composing = true }
        }

    }

    private var subtitle: String {
        guard let row else { return "" }
        let label = store.machines.count > 1 ? machine?.label : nil
        return [row.project, label].compactMap(\.self).joined(separator: " · ")
    }

    private var composer: some View {
        let running = timeline.running != nil
        return HStack(alignment: .bottom, spacing: 8) {
            TextField(running ? "Steer" : "Ask Rho to do something", text: $draft, axis: .vertical)
                .lineLimit(1 ... 6)
                .focused($composing)
                .padding(.leading, 18)
                .padding(.vertical, 12)
                .frame(minHeight: fieldHeight)
            if running {
                Button("Stop", systemImage: "stop.fill") { store.stop(key) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .tint(Color.rhoDanger)
            }
            if !draft.isEmpty || !running {
                Button(running ? "Steer" : "Send", systemImage: "arrow.up") {
                    store.send(draft.trimmingCharacters(in: .whitespacesAndNewlines), to: key)
                    draft = ""
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !connected)
            }
        }
        .controlSize(.large)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
    }
}
