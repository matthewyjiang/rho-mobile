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
            questionsOpen = seed.questionsOpen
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

/// An approval's answers: the default as the prominent button, the rest
/// beside it, and the text box a denial's reason goes in.
private struct Choices: View {
    let choices: [InputOption]
    let textHint: String?
    @Binding var text: String
    let pick: (String) -> Void

    var body: some View {
        if let textHint {
            TextField(textHint, text: $text)
                .padding(.horizontal, 14)
                .frame(minHeight: touchTarget)
                .background(.fill.tertiary, in: .capsule)
        }
        // Side by side while they fit, else one per row: an accessibility
        // text size, or three long labels.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons }
            VStack(alignment: .leading, spacing: 8) { buttons }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var buttons: some View {
        ForEach(choices, id: \.id) { choice in
            switch choice.kind {
            case .accept:
                Button(choice.label) { pick(choice.id) }
                    .buttonStyle(.glassProminent)
            case .reject:
                Button(choice.label, role: .destructive) { pick(choice.id) }
                    .buttonStyle(.glass)
            case .other:
                Button(choice.label) { pick(choice.id) }
                    .buttonStyle(.glass)
            }
        }
        .fixedSize()
    }
}
