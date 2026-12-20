import RhoMobileCore
import SwiftUI

/// A questionnaire (`InputForm.questions`), as a sheet: one section per
/// question, its choices as rows that check, and its own answer where it
/// takes one. Send answers them together; the sheet goes with its card
/// once the request closes, and stays, saying why, if the answer didn't
/// land.
struct QuestionsForm: View {
    let reason: String?
    let questions: [QuestionPrompt]
    /// Whether the answer is on its way.
    let sending: Bool
    /// Why the last answer didn't land, in rho's words.
    let problem: String?
    let send: ([String: [String]]) -> Void

    @State private var picked: [String: Set<String>] = [:]
    @State private var own: [String: String] = [:]
    @Environment(\.dismiss) private var dismiss
    @ScaledLayout private var layout

    init(
        reason: String?, questions: [QuestionPrompt], sending: Bool, problem: String?,
        send: @escaping ([String: [String]]) -> Void
    ) {
        self.reason = reason
        self.questions = questions
        self.sending = sending
        self.problem = problem
        self.send = send
        // What the agent suggests starts picked.
        _picked = State(initialValue: Dictionary(uniqueKeysWithValues: questions.map { ($0.id, Set($0.suggested)) }))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem {
                    Section { ProblemLabel(problem) }
                }
                if let reason {
                    Section { Markdown(text: reason).foregroundStyle(.secondary) }
                }
                ForEach(questions, id: \.id) { question in
                    Section {
                        ForEach(question.choices, id: \.value) { choice in
                            row(question, choice)
                        }
                        if question.takesText {
                            TextField("Or your own answer", text: binding(own: question), axis: .vertical)
                                .frame(minHeight: Control.hitArea.points)
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: layout[Space.part]) {
                            if let header = question.header {
                                Text(header)
                                    .font(.footnote)
                                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                            }
                            Text(question.prompt)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(Color(uiColor: .label))
                        }
                        .textCase(nil)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                    } footer: {
                        if let help = question.help { Text(help) }
                    }
                }
            }
            .disabled(sending)
            .navigationTitle(questions.count == 1 ? "Question" : "\(questions.count) questions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView().accessibilityLabel("Sending")
                    } else {
                        Button("Send", systemImage: "checkmark") { send(answers) }
                            .disabled(!complete)
                    }
                }
            }
        }
    }

    private func row(_ question: QuestionPrompt, _ choice: QuestionOption) -> some View {
        let on = picked[question.id, default: []].contains(choice.value)
        let symbol = question.multiple
            ? (on ? "checkmark.square.fill" : "square")
            : (on ? "largecircle.fill.circle" : "circle")
        return Button {
            var set = question.multiple ? picked[question.id, default: []] : []
            if on { set.remove(choice.value) } else { set.insert(choice.value) }
            picked[question.id] = set
            // One answer to a single-choice question: a pick or the user's own.
            if !question.multiple { own[question.id] = nil }
        } label: {
            VStack(alignment: .leading, spacing: layout[Row.detail]) {
                HStack(alignment: .firstTextBaseline, spacing: layout[Space.group]) {
                    Text(choice.label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: symbol)
                        .foregroundStyle(on && !sending ? Color.rhoAccent : Color.secondary)
                        .accessibilityHidden(true)
                }
                if let description = choice.description {
                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: Control.hitArea.points)
            .contentShape(.rect)
        }
        // Rows read as labels, not tinted buttons: primary text, secondary
        // details, which the system still greys while the form is disabled.
        .tint(.primary)
        .accessibilityValue(question.multiple ? "Multiple choice" : "Single choice")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func binding(own question: QuestionPrompt) -> Binding<String> {
        Binding { own[question.id, default: ""] } set: { text in
            own[question.id] = text
            if !question.multiple, !text.trimmingCharacters(in: .whitespaces).isEmpty { picked[question.id] = [] }
        }
    }

    /// Each question's answer: what's picked, then the user's own, once.
    private var answers: [String: [String]] {
        Dictionary(uniqueKeysWithValues: questions.map { question in
            let picks = question.choices.map(\.value).filter { picked[question.id, default: []].contains($0) }
            let text = own[question.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            let typed = text.isEmpty || picks.contains(text) ? [] : [text]
            return (question.id, picks + typed)
        })
    }

    private var complete: Bool {
        questions.allSatisfy { !$0.required || !(answers[$0.id] ?? []).isEmpty }
    }
}
