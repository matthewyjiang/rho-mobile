import RhoMobileCore
import SwiftUI

/// What a session's turn asks a person, above the composer: an approval's
/// buttons, a questionnaire's opener, a secret's field, or one line for a
/// request only the desktop answers.
struct InputCard: View {
    let input: InputPrompt
    /// The text box's text: a denial's reason, or the secret.
    @State var text = ""
    @State var questionsOpen = false
    /// The answer whose reason is being typed, where the reason opens
    /// from it.
    @State var denying: String?
    let answer: (InputReply) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Markdown(text: input.title).fontWeight(.semibold)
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
            Choices(choices: choices, textHint: textHint, enter: input.textEnter, text: $text, denying: $denying) { id in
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
        case let .secret(name, _):
            SecureField(name, text: $text)
                .textContentType(.password)
                .padding(.horizontal, 12)
                .frame(minHeight: touchTarget)
                .background(.fill.tertiary, in: .capsule)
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

/// How an approval card lays out its reason to deny: the two layouts the
/// user picks between. Once picked, the other and this type go.
enum ApprovalLayout {
    /// Three buttons; the reason field opens from Deny, with a confirm.
    case reasonOnDeny
    /// The reason field always shows, above Deny.
    case reasonShown
}

extension EnvironmentValues {
    @Entry var approvalLayout = ApprovalLayout.reasonOnDeny
}

/// A request's answers, one per row at full width so none is cut short at
/// any text size, the prominent one first. Its text box is a field of its
/// own: where the text is a reason for one answer, such as an approval's
/// Deny, it opens from that answer (or shows above it); where it goes with
/// any answer, such as a plan's feedback, it shows above them all.
private struct Choices: View {
    let choices: [InputOption]
    let textHint: String?
    /// The answer the text is a reason for, if it goes with one alone.
    let enter: String?
    @Binding var text: String
    /// The answer whose reason is being typed, waiting for its confirm.
    @Binding var denying: String?
    let pick: (String) -> Void
    @Environment(\.approvalLayout) private var layout
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 8) {
            if let id = denying, let reason = choices.first(where: { $0.id == id }) {
                // The field appears with the confirm, so it takes focus then.
                field.onAppear { typing = true }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { confirm(reason) }
                    VStack(spacing: 8) { confirm(reason) }
                }
            } else {
                if enter == nil { field }
                ForEach(choices, id: \.id) { choice in
                    if choice.id == enter {
                        if layout == .reasonShown { field }
                        wide(choice.label, role: .destructive) {
                            if layout == .reasonOnDeny {
                                denying = choice.id
                            } else {
                                pick(choice.id)
                            }
                        }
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
            denying = nil
        }
        .buttonStyle(.glass)
        wide(reason.label, role: .destructive) { pick(reason.id) }
            .buttonStyle(.glassProminent)
            .tint(Color.rhoDanger)
    }

    /// A text field that reads as one: left-aligned in a bordered box, not
    /// a capsule like the buttons, and focused by a tap anywhere in it.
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            // Taller rather than cut short when the card is short of room.
            .frame(minHeight: fieldHeight)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(.rect)
            .onTapGesture { typing = true }
            .background(.background, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.5)))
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
