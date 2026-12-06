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
    /// What the screen opens with, once: the keyboard up, and the first
    /// card's text and sheet.
    private let focusComposer: Bool
    private let card: CardSeed?

    init(key: SessionKey, draft: String = "", focusComposer: Bool = false, card: CardSeed? = nil) {
        self.key = key
        _draft = State(initialValue: draft)
        self.focusComposer = focusComposer
        self.card = card
    }

    private var row: SessionRow? { store.row(key) }
    private var transcript: Transcript {
        store.transcripts[key] ?? Transcript(entries: [], inputs: [], state: .idle)
    }
    private var machine: MachineSummary? { store.machine(key.machine) }
    private var connected: Bool { machine?.state.isConnected ?? false }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(transcript.entries.enumerated()), id: \.offset) { _, entry in
                    EntryView(entry: entry)
                }
                TurnLine(state: transcript.state)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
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
                if let input = transcript.inputs.first(where: \.forPerson), !composing {
                    let seed = card?.input == input.id ? card : nil
                    InputCard(input: input, text: seed?.text ?? "", questionsOpen: seed?.questionsOpen ?? false) { reply in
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

    private var running: Bool {
        switch transcript.state {
        case .running, .needsYou: true
        default: false
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(running ? "Steer" : "Ask Rho to do something", text: $draft, axis: .vertical)
                .lineLimit(1 ... 6)
                .focused($composing)
                .padding(.leading, 18)
                .padding(.vertical, 12)
                .frame(minHeight: touchTarget + 6)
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

/// The line under the last entry: how the turn stands.
private struct TurnLine: View {
    let state: TurnState

    var body: some View {
        switch state {
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Working")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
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
        case .idle:
            EmptyView()
        }
    }
}
