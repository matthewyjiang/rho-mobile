import RhoMobileCore
import SwiftUI

/// What a session's turn asks a person, above the composer: an approval's
/// buttons, a questionnaire's opener, a secret's field, or one line for a
/// request only the desktop answers.
struct InputCard: View {
    let input: InputPrompt
    let answer: (InputReply) -> Void
    @State private var text = ""
    @State private var questionsOpen = false
    @Environment(\.seed) private var seed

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
        .onAppear {
            questionsOpen = seed.sheet == .questions
            text = seed.denyReason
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

    @ViewBuilder private var form: some View {
        switch input.form {
        case let .choices(choices, textHint):
            Choices(choices: choices, textHint: textHint, text: $text) { id in
                answer(.choice(id: id, text: text))
            }
        case let .questions(reason, questions):
            HStack {
                Button("Decline", role: .destructive) { answer(.decline) }
                    .buttonStyle(.glass)
                Spacer()
                Button(questions.count == 1 ? "Answer" : "Answer \(questions.count) questions") {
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
                Button("Send") { answer(.secret(value: text)) }
                    .buttonStyle(.glassProminent)
                    .disabled(text.isEmpty)
            }
            .controlSize(.large)
        case .unsupported:
            Text("Answer this on the desktop.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// An approval's answers, laid out as the desktop's card: the ones that
/// let the turn go on side by side, then the text box with Deny.
private struct Choices: View {
    let choices: [InputOption]
    let textHint: String?
    @Binding var text: String
    let pick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Side by side while they fit, else full width, one per row.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons(goOn, fill: false) }
                VStack(spacing: 8) { buttons(goOn, fill: true) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    field
                    buttons(turnDown, fill: false)
                }
                VStack(spacing: 8) {
                    field
                    buttons(turnDown, fill: true)
                }
            }
        }
        .controlSize(.large)
    }

    private var goOn: [InputOption] { choices.filter { $0.kind != .reject } }
    private var turnDown: [InputOption] { choices.filter { $0.kind == .reject } }

    @ViewBuilder private var field: some View {
        if let textHint {
            TextField(textHint, text: $text)
                .padding(.horizontal, 16)
                .frame(minHeight: touchTarget + 4)
                .background(.fill.tertiary, in: .capsule)
        }
    }

    private func buttons(_ options: [InputOption], fill: Bool) -> some View {
        ForEach(options, id: \.id) { choice in
            let button = Button(role: choice.kind == .reject ? .destructive : nil) {
                pick(choice.id)
            } label: {
                Text(choice.label)
                    .frame(maxWidth: fill ? .infinity : nil)
            }
            if choice.kind == .accept {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.glass)
            }
        }
    }
}
