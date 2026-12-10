import RhoMobileCore
import SwiftUI

/// A plan to approve, as a sheet, so a long one has room at any text size:
/// the plan scrolls, and the feedback, which goes with any answer, sits
/// above the answers below it. The sheet goes with its card once the
/// request closes, and stays, saying why, if the answer didn't land.
struct PlanSheet: View {
    let title: String
    /// In Markdown.
    let plan: String
    let choices: [InputOption]
    /// The feedback's box.
    let feedback: TextBox
    @Binding var text: String
    /// Whether an answer is on its way.
    let sending: Bool
    /// Why the last answer didn't land, in rho's words.
    let problem: String?
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ScaledLayout private var layout

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: layout[Space.group]) {
                    // As is, as the card shows it.
                    Text(title).font(.headline)
                    Markdown(text: plan)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            // The plan stops at the answers rather than fading under them.
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            // A bar, so the plan scrolls under its edge effect. A field
            // tapped in one never sets its focus state (`SessionView`), but
            // nothing here reads it.
            .safeAreaBar(edge: .bottom) {
                VStack(alignment: .leading) {
                    if let problem { ProblemLabel(problem) }
                    Choices(
                        choices: choices, textBox: feedback, text: $text,
                        reasonOpen: .constant(false), pick: pick
                    )
                    .disabled(sending)
                }
                .padding(.horizontal)
                .padding(.bottom, layout[Space.sibling])
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                if sending {
                    ToolbarItem(placement: .confirmationAction) {
                        ProgressView().accessibilityLabel("Sending")
                    }
                }
            }
        }
    }
}
