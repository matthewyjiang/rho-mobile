#if DEBUG
import SwiftUI
import Textual

/// The same long Markdown drawn lazily and as one `StructuredText`, so
/// the gaps between blocks can be compared.
struct MarkdownSpacingMockup: View {
    @ScaledLayout private var layout
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: layout[Space.group]) {
                let blocks = MarkdownBlocks.blocks(in: Fixtures.markdownLongText)
                LazyVStack(alignment: .leading, spacing: Space.joined.points) {
                    ForEach(blocks.indices, id: \.self) { index in
                        MarkdownBlock(block: blocks[index], text: Fixtures.markdownLongText)
                            .padding(.bottom, Markdown.gap(after: index, in: blocks, typeSize: typeSize))
                    }
                }
                .textual.selectionContainer()
                .textual.textSelection(.enabled)
                .font(.subheadline)
                Divider()
                Markdown(text: Fixtures.markdownLongText)
                    .font(.subheadline)
            }
            .padding(layout[Space.paneInset])
        }
        .background(Color(.systemBackground))
    }
}
#endif
