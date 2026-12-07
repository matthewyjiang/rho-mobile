import RhoMobileCore
import SwiftUI

/// One session in a list, as the desktop's sidebar draws it: the project's
/// badge and name, what it's doing or when it last changed, then its title.
struct SessionRowView: View {
    let row: SessionRow
    /// The machine's label, shown when the list spans more than one.
    let machine: String?
    /// The time the mockups' clock stands at; nil follows the real one.
    let clock: Date?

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

    /// What it's doing: an icon where the section already says it, else
    /// how long ago it last changed.
    @ViewBuilder private var status: some View {
        switch row.activity {
        case .needsYou:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Color.rhoNeedsYou)
                .accessibilityLabel("Needs you")
        case .working:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Working")
        case .idle:
            // Counts from the real clock, a minute at a time.
            TimelineView(.everyMinute) { context in
                Text(shortAge(row.updated, now: clock ?? context.date))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}
