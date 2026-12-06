import RhoMobileCore
import SwiftUI

/// One session in a list, as the desktop's sidebar draws it: the project's
/// badge and name, what it's doing or when it last changed, then its title.
struct SessionRowView: View {
    let row: SessionRow
    /// The machine's label, shown when the list spans more than one.
    let machine: String?
    let age: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ProjectBadge(project: row.project)
                Text(row.project)
                    .foregroundStyle(.secondary)
                if let machine {
                    Text(machine)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                status
            }
            .font(.subheadline)
            .lineLimit(1)
            Text(row.title ?? "Untitled")
                .foregroundStyle(row.title == nil ? .secondary : .primary)
                .fontWeight(row.activity == .needsYou ? .semibold : .regular)
                .lineLimit(2)
        }
        .padding(.vertical, 4)
        .frame(minHeight: touchTarget)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var status: some View {
        switch row.activity {
        case .needsYou:
            Label("Needs you", systemImage: "exclamationmark.circle")
                .foregroundStyle(Color.rhoNeedsYou)
                .labelStyle(.titleAndIcon)
        case .working:
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("Working")
            }
            .foregroundStyle(.secondary)
        case .idle:
            Text(age)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}
