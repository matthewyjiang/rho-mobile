import RhoMobileCore
import SwiftUI

/// What a session's turn asks a person, above the composer: an approval's
/// buttons, a questionnaire's opener, a secret's field, or one line for a
/// request only the desktop answers.
struct InputCard: View {
    let input: InputPrompt
    /// The text box's text: a denial's reason, a plan's feedback, or the
    /// secret.
    @State var text = ""
    @State var questionsOpen = false
    /// Whether the reason for the answer it goes with is open, waiting for
    /// its confirm.
    @State var reasonOpen = false
    let answer: (InputReply) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                // As is, as the desktop shows it: the title quotes the
                // command or tool to approve, and Markdown in it could hide
                // part of what runs.
                Text(input.title).fontWeight(.semibold)
            } icon: {
                Image(systemName: icon).foregroundStyle(Color.rhoNeedsYou)
            }
            if let description = input.description, !description.isEmpty {
                Group {
                    // A secret's description says where it goes, which the
                    // agent may have written: shown as is, with no link
                    // text to hide a destination behind.
                    if case .secret = input.form { Text(description) } else { Markdown(text: description) }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            form
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private var icon: String {
        switch input.form {
        case .choices: "exclamationmark.triangle"
        case .questions: "questionmark.circle"
        case .secret: "key"
        case .unsupported: "desktopcomputer"
        }
    }

    @ViewBuilder private var form: some View {
        switch input.form {
        case let .choices(choices, textHint):
            Choices(choices: choices, textHint: textHint, enter: input.textEnter, text: $text, reasonOpen: $reasonOpen) { id in
                answer(.choice(id: id, text: text))
            }
        case let .questions(reason, questions):
            HStack {
                Button("Decline", role: .destructive) { answer(.decline) }
                    .buttonStyle(.glass)
                    .tint(Color.rhoDanger)
                Spacer()
                Button("Answer") {
                    questionsOpen = true
                }
                .buttonStyle(.glassProminent)
            }
            .controlSize(.large)
            .sheet(isPresented: $questionsOpen) {
                QuestionsForm(reason: reason, questions: questions) { answers in
                    answer(.questions(answers: answers))
                }
            }
        case let .secret(name, reason):
            if let reason {
                Markdown(text: reason).font(.subheadline)
            }
            SecureField(name, text: $text)
                .textContentType(.password)
                .fieldBox()
            HStack {
                Button("Decline", role: .destructive) { answer(.decline) }
                    .buttonStyle(.glass)
                    .tint(Color.rhoDanger)
                Spacer()
                // Spaces may be part of a secret; a pasted newline isn't.
                Button("Send") { answer(.secret(value: text.trimmingCharacters(in: .newlines))) }
                    .buttonStyle(.glassProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.large)
        case .unsupported:
            Text("Answer this on the desktop.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// A request's answers, one per row at full width so none is cut short at
/// any text size, the prominent one first. Its text box is a field of its
/// own: where the text is a reason for one answer, such as an approval's
/// Deny, it opens from that answer, with a confirm; where it goes with
/// any answer, such as a plan's feedback, it shows above them all.
private struct Choices: View {
    let choices: [InputOption]
    let textHint: String?
    /// The answer the text is a reason for, if it goes with one alone.
    let enter: InputOption?
    @Binding var text: String
    /// Whether `enter`'s reason is open, waiting for its confirm.
    @Binding var reasonOpen: Bool
    let pick: (String) -> Void
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 8) {
            if reasonOpen, let enter {
                // The field appears with the confirm, so it takes focus then.
                field.onAppear { typing = true }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { confirm(enter) }
                    VStack(spacing: 8) { confirm(enter) }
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

    /// A text field focused by a tap anywhere in its box.
    @ViewBuilder private var field: some View {
        if let textHint {
            // A vertical field's own hint stays on one line: at AX2,
            // "Reason to deny (optional)" read "Reason to deny (opti…". This
            // one wraps, as typed text does, and the box grows to hold it.
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(textHint)
                        .foregroundStyle(.placeholder)
                        .accessibilityHidden(true)
                }
                TextField(textHint, text: $text, prompt: Text(""), axis: .vertical)
                    .lineLimit(1 ... 4)
                    .focused($typing)
            }
            .fieldBox()
            .contentShape(.rect)
            .onTapGesture { typing = true }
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
