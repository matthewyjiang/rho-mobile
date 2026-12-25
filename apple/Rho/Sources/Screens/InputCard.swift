import RhoMobileCore
import SwiftUI

/// One request's card as it stands. The session screen keeps it, so it
/// outlasts the card while the keyboard hides it, and an answer on its
/// way still lands in it.
struct CardState {
    /// The text box's text: a denial's reason, a plan's feedback, or the
    /// secret.
    var text = ""
    /// Whether the questionnaire's or the plan's sheet is up.
    var sheetOpen = false
    /// Whether the reason for the answer it goes with is open, waiting for
    /// its confirm.
    var reasonOpen = false
    /// Whether an answer is on its way.
    var sending = false
    /// Why the last answer didn't land, in rho's words, until the next.
    var problem: String?
}

/// What a session's turn asks a person, above the composer: an approval's
/// buttons, a plan's or a questionnaire's opener, a secret's field, or one
/// line for a request only the desktop answers. An answer goes to the
/// client (`Store.answer`), and the card goes once the request closes,
/// answered here or elsewhere.
struct InputCard: View {
    let key: SessionKey
    let input: InputPrompt
    @Binding var state: CardState
    /// The most the title and the detail take before they scroll.
    let headerHeight: CGFloat
    @FocusState private var typingSecret: Bool
    @Environment(Store.self) private var store
    @ScaledLayout private var layout

    /// The header's most, the screen share scaled with the text as every
    /// other length in the card is: a fixed pixel cap would clip at
    /// accessibility sizes what fits whole at the default.
    private var cap: CGFloat { headerHeight * layout.unit }

    var body: some View {
        VStack(alignment: .leading, spacing: layout[CardLayout.section]) {
            // As tall as it is, up to `headerHeight`, where it scrolls: a
            // long command stays readable, and the answers stay on screen.
            // A plan's preview never scrolls: its lineLimit decides how many
            // whole lines fit, so it ends on a line with an ellipsis rather
            // than clipped mid-line, and its sheet has the whole of it.
            AtMost(height: cap) {
                if let plan {
                    ViewThatFits(in: .vertical) {
                        header(previewLines: 3)
                        header(previewLines: 2)
                        header(previewLines: 1)
                        VStack(alignment: .leading, spacing: Space.joined.points) {
                            ScrollView { title }.scrollBounceBehavior(.basedOnSize)
                            Text(Markdown.inline(plan.text))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    ViewThatFits(in: .vertical) {
                        header()
                        ScrollView { header() }.scrollBounceBehavior(.basedOnSize)
                    }
                }
            }
            // Not the sheets, presented from the card itself: their Close
            // stays enabled while an answer is on its way.
            form.disabled(state.sending)
            if let problem = state.problem { ProblemLabel(problem) }
        }
        .padding(layout[CardLayout.inset])
        .containerShape(.rect(cornerRadius: Radius.card.points))
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.card.points))
        .sheet(isPresented: $state.sheetOpen) { sheet }
    }

    private var approval: Bool {
        if case .choices(_, _, false) = input.form { true } else { false }
    }

    private var title: some View {
        Label {
            // As is, as the desktop shows it: the title quotes the
            // command or tool to approve, and Markdown in it could hide
            // part of what runs. Whole, for the same reason: the header
            // scrolls instead, when it is too tall.
            Text(verbatim: input.title)
                .font(approval ? .system(.subheadline, design: .monospaced) : .body.weight(.semibold))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon).foregroundStyle(Color.rhoWarning)
        }
    }

    /// The title, and the detail. `previewLines` caps a plan's preview:
    /// the most lines the card offers that fit whole.
    private func header(previewLines: Int = 3) -> some View {
        VStack(alignment: .leading, spacing: layout[CardLayout.section]) {
            title
            if let description = input.description, !description.isEmpty {
                Group {
                    if case .secret = input.form {
                        // A secret's description says where it goes, from
                        // the server's config, which the agent may have
                        // written: shown as is, with no link text to hide
                        // it behind.
                        Text(verbatim: description)
                    } else if approval {
                        Text(verbatim: description)
                            .monospaced()
                            .fixedSize(horizontal: false, vertical: true)
                    } else if plan != nil {
                        // The plan's start; the whole of it is in its sheet.
                        Text(Markdown.inline(description)).lineLimit(previewLines)
                    } else {
                        Markdown(text: description)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The plan's or the questionnaire's sheet.
    @ViewBuilder private var sheet: some View {
        if let plan {
            PlanSheet(
                title: input.title, plan: plan.text, choices: plan.choices, feedback: plan.feedback,
                text: $state.text, sending: state.sending, problem: state.problem
            ) { id in
                answer(.choice(id: id, text: state.text))
            }
        } else if case let .questions(reason, questions) = input.form {
            QuestionsForm(reason: reason, questions: questions, sending: state.sending, problem: state.problem) { answers in
                answer(.questions(answers: answers))
            }
        }
    }

    private var icon: String {
        switch input.form {
        case .choices: "exclamationmark.triangle"
        case .questions: "questionmark.circle"
        case .secret: "key"
        case .unsupported: "desktopcomputer"
        }
    }

    /// A plan to approve: the description, with feedback on it that goes
    /// with any answer. The plan, its feedback and its answers are read
    /// together in a sheet of their own, where a long plan has room.
    private var plan: (text: String, choices: [InputOption], feedback: TextBox)? {
        guard case let .choices(choices, feedback?, true) = input.form,
              let description = input.description, !description.isEmpty
        else { return nil }
        return (description, choices, feedback)
    }

    @ViewBuilder private var form: some View {
        switch input.form {
        case let .choices(choices, textBox, _):
            if plan != nil {
                Button {
                    state.sheetOpen = true
                } label: {
                    Text("Review plan").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            } else {
                Choices(choices: choices, textBox: textBox, text: $state.text, reasonOpen: $state.reasonOpen) { id in
                    answer(.choice(id: id, text: state.text))
                }
            }
        case .questions:
            HStack {
                Button("Decline", role: .destructive) { answer(.decline) }
                    .buttonStyle(.glass)
                    .tint(Color.rhoDanger)
                Spacer()
                Button("Answer") {
                    state.sheetOpen = true
                }
                .buttonStyle(.glassProminent)
            }
            .controlSize(.large)
        case let .secret(name, reason):
            if let reason {
                Markdown(text: reason).font(.subheadline)
            }
            SecureField(name, text: $state.text)
                .textContentType(.password)
                .focused($typingSecret)
                .fieldBox(focus: $typingSecret)
            HStack {
                Button("Decline", role: .destructive) { answer(.decline) }
                    .buttonStyle(.glass)
                    .tint(Color.rhoDanger)
                Spacer()
                // Spaces may be part of a secret; a pasted newline isn't.
                Button("Send") { answer(.secret(value: state.text.trimmingCharacters(in: .newlines))) }
                    .buttonStyle(.glassProminent)
                    .disabled(state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.large)
        case .unsupported:
            Text("Answer this on the desktop.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    /// Sends `reply`. Once it lands the request closes and the card goes,
    /// still sending, so nothing answers it twice; if it doesn't, the card
    /// stays, with what was typed, and says why.
    private func answer(_ reply: InputReply) {
        guard let action = store.write(for: key) else { return }
        state.sending = true
        state.problem = nil
        Task {
            do {
                try await store.answer(action, input: input, reply)
            } catch {
                state.problem = store.words(of: error)
                state.sending = false
            }
        }
    }
}

/// Its one view, offered at most `height` and as tall as that view is.
/// `frame(maxHeight:)` takes all it is offered up to `height` instead,
/// and centers a shorter view in it: a short title floated in space.
private struct AtMost: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: min(proposal.height ?? height, height))) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A request's answers, one per row at full width so none is cut short at
/// any text size, the prominent one first. Its text box is a field of its
/// own: where the text is a reason for one answer (`TextBox.enter`), such
/// as an approval's Deny, it opens from that answer, with a confirm; where
/// it goes with any answer, such as a plan's feedback, it shows above them
/// all.
struct Choices: View {
    let choices: [InputOption]
    let textBox: TextBox?
    @Binding var text: String
    /// Whether the reason for `textBox.enter` is open, waiting for its
    /// confirm.
    @Binding var reasonOpen: Bool
    let pick: (String) -> Void
    @FocusState private var typing: Bool

    /// The answer the text is a reason for, if it goes with one alone.
    private var enter: InputOption? {
        guard let id = textBox?.enter else { return nil }
        return choices.first { $0.id == id }
    }

    var body: some View {
        VStack {
            if reasonOpen, let enter {
                // The field appears with the confirm, so it takes focus then.
                field.onAppear { typing = true }
                ViewThatFits(in: .horizontal) {
                    HStack { confirm(enter) }
                    VStack { confirm(enter) }
                }
            } else {
                if enter == nil { field }
                ForEach(choices, id: \.id) { choice in
                    if choice.id == enter?.id {
                        wide(choice.label, role: .destructive) { reasonOpen = true }
                            .buttonStyle(.glass)
                            .tint(Color.rhoDanger)
                    } else if choice.id == prominent {
                        wide(choice.label) { pick(choice.id) }.buttonStyle(.glassProminent)
                    } else {
                        wide(choice.label) { pick(choice.id) }.buttonStyle(.glass)
                    }
                }
            }
        }
        .controlSize(.large)
    }

    /// The answer that lets the turn go on, else the first, as the
    /// desktop's card picks its primary one.
    private var prominent: String? {
        (choices.first { $0.kind == .accept } ?? choices.first)?.id
    }

    /// Cancel, and the answer that sends the reason.
    @ViewBuilder private func confirm(_ reason: InputOption) -> some View {
        wide("Cancel") {
            text = ""
            reasonOpen = false
        }
        .buttonStyle(.glass)
        wide(reason.label, role: .destructive) { pick(reason.id) }
            .buttonStyle(.glassProminent)
            .tint(Color.rhoDanger)
    }

    @ViewBuilder private var field: some View {
        if let textBox {
            WrappingField(hint: textBox.hint, text: $text, lines: 1 ... 4, focus: $typing, identifier: "Text box")
                .fieldBox(focus: $typing)
        }
    }

    private func wide(_ label: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Text(label)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
    }
}
