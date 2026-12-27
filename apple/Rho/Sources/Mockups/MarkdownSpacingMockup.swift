#if DEBUG
import SwiftUI

/// The same long Markdown drawn lazily and as one `StructuredText`, so
/// the gaps between blocks can be compared.
struct MarkdownSpacingMockup: View {
    @ScaledLayout private var layout

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: layout[Space.group]) {
                Markdown(text: Fixtures.markdownLongText)
                    .font(.subheadline)
                Divider()
                Markdown(text: Fixtures.markdownLongText, lazy: false)
                    .font(.subheadline)
            }
            .padding(layout[Space.paneInset])
        }
        .background(Color(.systemBackground))
    }
}
#endif
