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
    /// Whether Deny waits for its confirm, where the reason opens from it.
    @State var denying = false
    let answer: (InputReply) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Markdown(text: input.title).fontWeight(.semibold)
            } icon: {
                Image(systemName: icon).foregroundStyle(Color.rhoNeedsYou)
            }
            if let description = input.description, !description.isEmpty {
                Text(description)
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
            Choices(choices: choices, textHint: textHint, text: $text, denying: $denying) { id in
                answer(.choice(id: id, text: text))
            }
        case let .questions(reason, questions):
            HStack {
                Button("Decline", role: .destructive) { answer(.decline) }
                    .buttonStyle(.glass)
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

/// An approval's answers, one per row at full width so none is cut short
/// at any text size: those that let the turn go on, the prominent one
/// first, then Deny, and the reason to deny as a field of its own.
private struct Choices: View {
    let choices: [InputOption]
    let textHint: String?
    @Binding var text: String
    /// Whether Deny was tapped and waits for its confirm.
    @Binding var denying: Bool
    let pick: (String) -> Void
    @Environment(\.approvalLayout) private var layout

    var body: some View {
        VStack(spacing: 8) {
            if denying, let reject = turnDown.first {
                field
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { confirm(reject) }
                    VStack(spacing: 8) { confirm(reject) }
                }
            } else {
                ForEach(goOn, id: \.id) { choice in
                    if choice.kind == .accept {
                        wide(choice.label) { pick(choice.id) }.buttonStyle(.glassProminent)
                    } else {
                        wide(choice.label) { pick(choice.id) }.buttonStyle(.glass)
                    }
                }
                if layout == .reasonShown { field }
                ForEach(turnDown, id: \.id) { choice in
                    wide(choice.label, role: .destructive) {
                        if layout == .reasonOnDeny, textHint != nil { denying = true } else { pick(choice.id) }
                    }
                    .buttonStyle(.glass)
                    .tint(Color.rhoDanger)
                }
            }
        }
        .controlSize(.large)
    }

    private var goOn: [InputOption] { choices.filter { $0.kind != .reject } }
    private var turnDown: [InputOption] { choices.filter { $0.kind == .reject } }

    /// Cancel and the Deny that sends the reason.
    @ViewBuilder private func confirm(_ reject: InputOption) -> some View {
        wide("Cancel") {
            text = ""
            denying = false
        }
        .buttonStyle(.glass)
        wide(reject.label, role: .destructive) { pick(reject.id) }
            .buttonStyle(.glassProminent)
            .tint(Color.rhoDanger)
    }

    /// A text field that reads as one: left-aligned in a bordered box,
    /// not a capsule like the buttons.
    @ViewBuilder private var field: some View {
        if let textHint {
            // iOS cuts a field's own hint to one line, so at large text
            // sizes it ends in "…"; this one wraps, as typed text does, and
            // the field grows to hold it.
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(textHint)
                        .foregroundStyle(.placeholder)
                        .accessibilityHidden(true)
                }
                TextField(textHint, text: $text, prompt: Text(""), axis: .vertical)
                    .lineLimit(1 ... 4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            // As tall as the buttons, and taller rather than cut short when
            // the card is short of room.
            .frame(minHeight: touchTarget + 6)
            .fixedSize(horizontal: false, vertical: true)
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
