import RhoMobileCore
import SwiftUI
import Textual

/// Markdown as the transcript shows it, through Textual: headings, lists,
/// quotes, tables and code blocks that scroll sideways, math, and images,
/// drawn as rho-ui's desktop draws a message (GitHub's shapes, its heading
/// sizes) in the app's colors and text sizes. A message's images come from
/// its session's machine (`Pictures`), each where its text names it; a tap
/// opens one full screen, and VoiceOver reads each by its alt text.
struct Markdown: View {
    let text: String
    /// The message it is, whose images it shows; nil for text that shows
    /// none, as a request's.
    var entry: UInt32?
    @Environment(\.pictureSource) private var source
    /// Opens when the message first shows, so the loader can wait without
    /// changing this view's identity. Even in a lazy stack, off-screen rows
    /// near the viewport can be prefetched; a message does not fetch its
    /// images until it comes into view.
    @State private var visible = PictureVisibility()

    var body: some View {
        // Keep plain Markdown off `Pictures` observation and visibility
        // tracking; for messages with inline images, identity depends only
        // on retry count so first sight never destroys and rebuilds
        // `StructuredText`.
        let hasPictures = entry != nil && text.utf8.contains("![".utf8)
        let identity = hasPictures
            ? "\(source.map { $0.pictures.retries[$0.session] ?? 0 } ?? 0)"
            : "plain"
        // Textual lays every block of one `StructuredText` out eagerly.
        // A long transcript message is split into rows of the session's
        // lazy stack instead: a `LazyVStack` nested in the prompt bubble
        // or the latest turn still builds every block.
        rendered(text, hasPictures: hasPictures)
        // Its pictures read again once its session's unread ones are
        // asked for again. First sight does not rebuild the text.
        .id(identity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(entry == nil ? "" : "Message")
        .background(alignment: .bottom) {
            if hasPictures {
                Color.clear.onScrollVisibilityChange(threshold: 0.01) { shown in
                    if shown { visible.show() }
                }
                if let source, let entry {
                    PictureMentions(pictures: source.pictures, mentions: source.pictures.mentioned(in: source.session, entry: entry))
                }
            }
        }
    }

    private func rendered(_ text: String, hasPictures: Bool) -> some View {
        styled(StructuredText(text, parser: MessageParser()), hasPictures: hasPictures)
    }

    /// The collapsed gap Textual puts between `blocks[index]` and the next
    /// block: the larger of this block's bottom spacing and the next top.
    static func gap(after index: Int, in blocks: [MarkdownBlocks.Block], typeSize: DynamicTypeSize) -> CGFloat {
        guard index + 1 < blocks.count else { return 0 }
        let current = blocks[index].spacing
        let next = blocks[index + 1].spacing
        let em = UIFont.preferredFont(
            forTextStyle: .subheadline,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        ).pointSize
        return max(current.bottom, next.top) * em
    }

    private func styled(_ text: StructuredText, hasPictures: Bool) -> some View {
        text
            .textual.structuredTextStyle(RhoMarkdownStyle())
            .textual.textSelection(.enabled)
            .textual.imageAttachmentLoader(
                PictureLoader(source: hasPictures ? source : nil, entry: entry, visible: hasPictures ? visible : nil)
            )
            .environment(\.openURL, OpenURLAction { url in
                if let src = PictureLink.src(of: url) {
                    if let key = key(src) { source?.pictures.tapped(key) }
                    return .handled
                }
                // A picture written as a link to its image (`[![alt](plot.png)](plot.png)`)
                // stays a link in Foundation's Markdown. Open the image it names
                // rather than handing the relative address to iOS.
                guard let src = imageLink(url), let key = key(src), let source else { return .systemAction }
                Task {
                    if case .shown = await source.pictures.load(key) {
                        source.pictures.tapped(key)
                    }
                }
                return .handled
            })
    }

    /// The first words of Markdown `text` as plain text, as rho-ui's
    /// `plain::lead(text, Words)` reads them: the first paragraph, heading,
    /// quote or first list item, past code and tables, with its markup, images
    /// and math delimiters read away. Foundation's presentation intent
    /// carries the block structure its rendered characters flatten away.
    @MainActor
    static func lead(_ text: String) -> String {
        guard let markdown = try? MessageParser().attributedString(for: text) else { return "" }
        var chosen: PresentationIntent?
        var previous: PresentationIntent?
        var lead = ""
        for run in markdown.runs {
            guard let intent = run.presentationIntent else { continue }
            if chosen == nil, !opensLead(intent) { continue }
            if let chosen, !sameLead(intent, as: chosen) { break }
            // Foundation drops the newlines between blocks; insert the
            // space a plain-text rendering needs before normalization.
            if let previous, previous != intent, !lead.isEmpty, lead.last?.isWhitespace == false {
                lead += " "
            }
            if chosen == nil { chosen = intent }
            lead += words(in: run, of: markdown)
            previous = intent
        }
        return lead.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `prose` as inline Markdown, for a preview that keeps links and
    /// emphasis but no blocks.
    @MainActor static func inline(_ prose: String) -> AttributedString {
        let parser = AttributedStringMarkdownParser(
            baseURL: nil,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )
        return (try? parser.attributedString(for: prose)) ?? AttributedString(prose)
    }

    private func key(_ src: String) -> PictureKey? {
        guard let source, let entry else { return nil }
        return source.key(.file(entry: entry, src: src))
    }

    /// The address `url` names if it is an image file on the session's
    /// machine; a web or app link opens as it did.
    private func imageLink(_ url: URL) -> String? {
        // One letter is a Windows drive, as rho-ui's `scheme` reads it,
        // not a URL scheme.
        guard url.scheme == nil || url.scheme == "file" || url.scheme?.count == 1 else { return nil }
        let formats: Set = ["avif", "bmp", "gif", "heic", "heif", "jpeg", "jpg", "png", "tif", "tiff", "webp"]
        return formats.contains(url.pathExtension.lowercased()) ? url.absoluteString : nil
    }
}

/// Top-level Markdown blocks, so a long message can render lazily.
/// Textual's parser does not expose source ranges, so the split walks the
/// same presentation intents Textual lays out: a list, a fence, a table
/// and a quote stay one block, and reference links resolve against the
/// whole message.
@MainActor
enum MarkdownBlocks {
    /// Above this many blocks, the transcript builds only the ones on screen.
    static let lazyAfter = 8
    /// Blocks drawn on first paint at the end the session opens on, before
    /// visibility can name the ones on screen. A long paste is hundreds of
    /// blocks; drawing them all to find the bottom is what stalled layout.
    static let nearby = 16

    struct Block {
        let markup: String
        let content: AttributedString
        let spacing: (top: CGFloat, bottom: CGFloat)
    }

    private static var cache: [String: [Block]] = [:]
    private static var cacheOrder: [String] = []

    static func blocks(in text: String) -> [Block] {
        if let hit = cache[text] { return hit }
        let parsed = (try? MessageParser().attributedString(for: text)) ?? AttributedString()
        var blocks: [Block] = []
        var current: PresentationIntent.IntentType?
        var start = parsed.startIndex
        var started = false

        func flush(upTo end: AttributedString.Index) {
            guard started, start < end else { return }
            let slice = AttributedString(parsed[start ..< end])
            blocks.append(
                Block(
                    markup: "\(blocks.count):\(String(slice.characters))",
                    content: slice,
                    spacing: spacing(for: current)
                )
            )
        }

        for run in parsed.runs {
            let intent = run.presentationIntent?.components.last
            if !started {
                current = intent
                start = run.range.lowerBound
                started = true
                continue
            }
            if intent != current {
                flush(upTo: run.range.lowerBound)
                current = intent
                start = run.range.lowerBound
            }
        }
        flush(upTo: parsed.endIndex)
        cache[text] = blocks
        cacheOrder.append(text)
        if cacheOrder.count > 48 {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
        return blocks
    }

    /// A stand-in height until the block has been drawn: its text at the
    /// transcript's line height, plus the block's own margins.
    static func estimatedHeight(of block: Block, typeSize: DynamicTypeSize) -> CGFloat {
        if let hit = heights[block.markup] { return hit }
        let font = UIFont.preferredFont(
            forTextStyle: .subheadline,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        )
        let chars = max(block.content.characters.count, 1)
        let columns = 40 // layout: a stand-in line length until the block is drawn
        let lines = (chars + columns - 1) / columns
        let em = font.pointSize
        return CGFloat(lines) * font.lineHeight + (block.spacing.top + block.spacing.bottom) * em
    }

    static func remember(height: CGFloat, of block: Block) {
        heights[block.markup] = height
    }

    private static var heights: [String: CGFloat] = [:]

    /// Unscaled em spacing, matching `RhoMarkdownStyle`.
    static func spacing(for intent: PresentationIntent.IntentType?) -> (top: CGFloat, bottom: CGFloat) {
        switch intent?.kind {
        case .header:
            let heading = MarkdownLayout.headingBlock.value
            return (heading.top ?? 0, heading.bottom ?? 0)
        case .thematicBreak:
            let rule = MarkdownLayout.thematicBreakBlock.value
            return (rule.top ?? 0, rule.bottom ?? 0)
        default:
            let prose = MarkdownLayout.proseBlock.value
            return (prose.top ?? 0, prose.bottom ?? 0)
        }
    }
}

/// One block of a long message. Off-screen blocks keep a stand-in height
/// so opening at the bottom does not draw every block on the way there.
struct MarkdownBlockSlot: View {
    let block: MarkdownBlocks.Block
    let text: String
    var entry: UInt32?
    let index: Int
    let count: Int
    let opensAtBottom: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var visible = false

    var body: some View {
        let nearby = opensAtBottom
            ? index >= max(0, count - MarkdownBlocks.nearby)
            : index < MarkdownBlocks.nearby
        Group {
            if visible || nearby {
                MarkdownBlock(block: block, text: text, entry: entry)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        MarkdownBlocks.remember(height: height, of: block)
                    }
            } else {
                Color.clear
                    .frame(height: MarkdownBlocks.estimatedHeight(of: block, typeSize: typeSize))
                    .onScrollVisibilityChange(threshold: 0.01) { shown in
                        if shown { visible = true }
                    }
            }
        }
    }
}

/// One top-level block of a long transcript message, drawn on its own so
/// the session's lazy stack can leave the others unbuilt.
struct MarkdownBlock: View {
    let block: MarkdownBlocks.Block
    let text: String
    var entry: UInt32?
    @Environment(\.pictureSource) private var source
    @State private var visible = PictureVisibility()

    var body: some View {
        let hasPictures = entry != nil && text.utf8.contains("![".utf8)
        StructuredText(block.markup, parser: ParsedMarkdown(content: block.content))
            .textual.structuredTextStyle(RhoMarkdownStyle())
            .textual.textSelection(.enabled)
            .textual.imageAttachmentLoader(
                PictureLoader(source: hasPictures ? source : nil, entry: entry, visible: hasPictures ? visible : nil)
            )
            .environment(\.openURL, OpenURLAction { url in
                if let src = PictureLink.src(of: url) {
                    if let key = key(src) { source?.pictures.tapped(key) }
                    return .handled
                }
                guard let src = imageLink(url), let key = key(src), let source else { return .systemAction }
                Task {
                    if case .shown = await source.pictures.load(key) {
                        source.pictures.tapped(key)
                    }
                }
                return .handled
            })
            .background {
                if hasPictures {
                    Color.clear.onScrollVisibilityChange(threshold: 0.01) { shown in
                        if shown { visible.show() }
                    }
                }
            }
    }

    private func key(_ src: String) -> PictureKey? {
        guard let source, let entry else { return nil }
        return source.key(.file(entry: entry, src: src))
    }

    private func imageLink(_ url: URL) -> String? {
        guard url.scheme == nil || url.scheme == "file" || url.scheme?.count == 1 else { return nil }
        let formats: Set = ["avif", "bmp", "gif", "heic", "heif", "jpeg", "jpg", "png", "tif", "tiff", "webp"]
        return formats.contains(url.pathExtension.lowercased()) ? url.absoluteString : nil
    }
}

/// Renders one already-parsed block. The message was parsed whole, so
/// this slice keeps resolved links, list structure and code.
private struct ParsedMarkdown: MarkupParser {
    let content: AttributedString

    func attributedString(for _: String) throws -> AttributedString {
        content
    }
}

/// The plain text `run` adds to a lead: none for an image, its formula's
/// source without its dollars for math, and its characters otherwise.
private func words(in run: AttributedString.Runs.Run, of markdown: AttributedString) -> String {
    if run.imageURL != nil { return "" }
    guard let attachment = run.attributes[keyPath: \.textual.attachment] else {
        return String(markdown[run.range].characters)
    }
    let source = attachment.description
    let dollars = source.hasPrefix("$$") ? 2 : source.hasPrefix("$") ? 1 : 0
    guard dollars > 0, source.count > dollars * 2 else { return source }
    return String(source.dropFirst(dollars).dropLast(dollars))
}

/// Whether `intent` belongs to the block `chosen` began. A quote keeps its
/// paragraphs and nested list, and a first list item its paragraphs, nested
/// quotes and nested list, as the Markdown node rho-ui stringifies does;
/// each run's presentation intent names a different paragraph. Components
/// run inward out, so the outer list item or quote is the lead's container.
private func sameLead(_ intent: PresentationIntent, as chosen: PresentationIntent) -> Bool {
    if intent == chosen { return true }
    guard let container = leadContainer(in: chosen), let other = leadContainer(in: intent) else { return false }
    return container == other
}

/// The outermost list item or quote `intent` is in, if either contains the
/// block a lead chose.
private func leadContainer(in intent: PresentationIntent) -> PresentationIntent.IntentType? {
    let quote = intent.components.lastIndex { $0.kind == .blockQuote }
    let item = intent.components.lastIndex { if case .listItem = $0.kind { true } else { false } }
    switch (quote, item) {
    case let (quote?, item?):
        return intent.components[max(quote, item)]
    case let (quote?, nil):
        return intent.components[quote]
    case let (nil, item?):
        return intent.components[item]
    case (nil, nil):
        return nil
    }
}

/// Whether `intent` can start a lead. A quote or first list item can start
/// in code or a table: rho-ui chooses the whole Markdown node, whose plain
/// text includes those children. Only a top-level code block or table is
/// skipped.
private func opensLead(_ intent: PresentationIntent) -> Bool {
    leadContainer(in: intent) != nil || leadsWords(intent)
}

/// Whether `intent` is a block rho-ui's `Lead::Words` takes, and not a
/// code block or a table, whose cells it doesn't read as a lead.
private func leadsWords(_ intent: PresentationIntent) -> Bool {
    var words = false
    for component in intent.components {
        switch component.kind {
        case .codeBlock, .table, .tableHeaderRow, .tableRow, .tableCell:
            return false
        case .paragraph, .header, .blockQuote, .listItem:
            words = true
        default:
            continue
        }
    }
    return words
}

// MARK: Parsing

/// Markdown as rho's messages write it, read by Textual's own parser, with
/// `$…$` math, and each image a link to itself (`PictureLink`), so a tap
/// opens it: Textual draws an image where taps don't reach, and opens the
/// link under it.
@MainActor
struct MessageParser: MarkupParser {
    func attributedString(for input: String) throws -> AttributedString {
        var parsed = try AttributedStringMarkdownParser(baseURL: nil, syntaxExtensions: [.math])
            .attributedString(for: input)
        parsed = prices(in: parsed)
        let pictures = parsed.runs.compactMap { run -> (Range<AttributedString.Index>, URL)? in
            guard let url = run.imageURL, run.link == nil || run.link?.absoluteString == url.absoluteString else { return nil }
            return (run.range, url)
        }
        for (range, url) in pictures {
            parsed[range].link = PictureLink.url(src: url.absoluteString)
        }
        return parsed
    }

    /// Textual's math pattern takes any two dollars, so prices such as
    /// "$10 or $20" lose their signs. Put back as prose each false formula,
    /// under the rule rho-ui uses: no whitespace inside the dollars, and no
    /// digit after the closing one.
    private func prices(in parsed: AttributedString) -> AttributedString {
        var output = AttributedString()
        for run in parsed.runs {
            let slice = parsed[run.range]
            guard let attachment = run.attributes[keyPath: \.textual.attachment],
                  String(slice.characters[...]) == "\u{FFFC}",
                  !isFormula(attachment.description, next: character(after: run.range, in: parsed))
            else {
                output.append(slice)
                continue
            }
            var attributes = run.attributes
            attributes[keyPath: \.textual.attachment] = nil
            output.append(AttributedString(attachment.description, attributes: attributes))
        }
        return output
    }

    private func character(after range: Range<AttributedString.Index>, in parsed: AttributedString) -> Character? {
        guard range.upperBound < parsed.endIndex else { return nil }
        return parsed.characters[range.upperBound]
    }

    private func isFormula(_ source: String, next: Character?) -> Bool {
        // The price rule is for inline math alone; a display equation's
        // delimiters may have spaces inside them.
        if source.hasPrefix("$$"), source.hasSuffix("$$") { return true }
        let inner = source.trimmingCharacters(in: CharacterSet(charactersIn: "$"))
        guard let first = inner.first, let last = inner.last else { return false }
        return !first.isWhitespace && !last.isWhitespace && !(next?.isNumber ?? false)
    }
}

/// The link a message's image carries: its address as the text wrote it.
enum PictureLink {
    static let scheme = "rho-picture"

    static func url(src: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.path = "picture"
        components.queryItems = [URLQueryItem(name: "src", value: src)]
        return components.url
    }

    /// The address `url` links to, if it is a picture's link.
    static func src(of url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "src" }?.value
    }
}

// MARK: Images

/// Whether a message has come into the transcript's scroll view. The
/// loader waits on this so first sight does not rebuild the Markdown.
@MainActor
final class PictureVisibility {
    private var shown = false
    private var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]

    func show() {
        guard !shown else { return }
        shown = true
        let pending = waiters.values
        waiters = [:]
        for waiter in pending { waiter.resume(returning: true) }
    }

    func wait() async throws {
        if shown { return }
        try Task.checkCancellation()
        let id = UUID()
        let resumed: Bool = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if shown {
                    continuation.resume(returning: true)
                } else if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.cancel(id)
            }
        }
        if !resumed { throw CancellationError() }
    }

    private func cancel(_ id: UUID) {
        waiters.removeValue(forKey: id)?.resume(returning: false)
    }
}

/// Loads a message's images for Textual: each from `Pictures`, decoded to
/// the screen's size, or in its place why it can't show. Outside a
/// transcript nothing loads, and the image's alt text shows. In a
/// transcript the load waits until the message first shows.
struct PictureLoader: AttachmentLoader {
    let source: PictureSource?
    let entry: UInt32?
    let visible: PictureVisibility?

    func attachment(for url: URL, text: String, environment _: ColorEnvironmentValues) async throws -> AnyAttachment {
        guard let source, let entry else { throw CancellationError() }
        if let visible { try await visible.wait() }
        let src = url.absoluteString
        let name = text.isEmpty ? src : text
        let key = source.key(.file(entry: entry, src: src))
        // Textual sizes an attachment once, when the loader returns. Wait
        // until the header size or the failure is known, so that size is
        // the one the picture or the missing card will keep.
        switch try await source.pictures.prepare(key, name: name) {
        case let .shown(thumbnail):
            return AnyAttachment(PictureAttachment(key: key, name: name, thumbnail: thumbnail) as any Textual.Attachment)
        case let .sized(pixels):
            return AnyAttachment(
                LoadingPicture(key: key, name: name, src: src, pixels: pixels, pictures: source.pictures) as any Textual.Attachment
            )
        case let .refused(why), let .unread(why):
            return AnyAttachment(MissingPicture(key: key, name: name, detail: "\(src) · \(why)") as any Textual.Attachment)
        }
    }
}

/// A message image whose header size is known and whose bitmap is still
/// decoding: the box it will keep, filled when the thumbnail arrives, or
/// the missing-file card inside that box if decode fails.
struct LoadingPicture: Attachment {
    let key: PictureKey
    let name: String
    let src: String
    let pixels: CGSize
    let pictures: Pictures

    var description: String { name }

    var body: some View {
        LoadingPictureView(key: key, name: name, src: src, pictures: pictures)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, in environment: TextEnvironmentValues) -> CGSize {
        PictureMetrics.messageImage(pixels: pixels, proposal: proposal, size: environment.dynamicTypeSize)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key && lhs.pixels == rhs.pixels }

    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(pixels.width)
        hasher.combine(pixels.height)
    }
}

/// Draws a decoding message image into the box its header reserved.
private struct LoadingPictureView: View {
    let key: PictureKey
    let name: String
    let src: String
    let pictures: Pictures

    var body: some View {
        switch pictures.outcomes[key] {
        case .shown?:
            if let thumbnail = pictures.cached(key) {
                Image(decorative: thumbnail.image, scale: 1)
                    .resizable()
                    .clipShape(.rect(cornerRadius: CGFloat(thumbnail.image.width) * PictureLayout.imageCornerRatio))
            } else {
                Rectangle().fill(.fill.quaternary)
            }
        case let .refused(why)?, let .unread(why)?:
            PictureProblem(name: name, why: "\(src) · \(why)")
                .background(.fill.quaternary, in: .rect(cornerRadius: Radius.content.points))
                .overlay(RoundedRectangle(cornerRadius: Radius.content.points).strokeBorder(.separator))
        case nil:
            Rectangle().fill(.fill.quaternary)
        }
    }
}

/// A message's image, at its own size in pixels, as the desktop draws one,
/// but no wider than the text and no taller than 24 rem (rho-ui's
/// `MAX_HEIGHT_REMS`, 384 pt at the default text size), its shape kept.
struct PictureAttachment: Attachment {
    let key: PictureKey
    let name: String
    let thumbnail: Thumbnail

    var description: String { name }

    var body: some View {
        // Textual draws this into the place it sized, scaled from the
        // decode's own size: the corners scale with it.
        Image(decorative: thumbnail.image, scale: 1)
            .resizable()
            .clipShape(.rect(cornerRadius: CGFloat(thumbnail.image.width) * PictureLayout.imageCornerRatio))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, in environment: TextEnvironmentValues) -> CGSize {
        PictureMetrics.messageImage(pixels: thumbnail.pixels, proposal: proposal, size: environment.dynamicTypeSize)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }

    func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

/// What shows in place of a message's image that can't: its name, and its
/// address and why, on a card of one size for its text size, as Textual
/// sizes an attachment before it draws it. A tap on one that couldn't be
/// fetched yet fetches it again.
struct MissingPicture: Attachment {
    let key: PictureKey
    let name: String
    let detail: String

    var description: String { name }

    var body: some View {
        MissingPictureCard(name: name, detail: detail)
    }

    func sizeThatFits(_: ProposedViewSize, in environment: TextEnvironmentValues) -> CGSize {
        PictureMetrics.missingCard(environment.dynamicTypeSize)
    }
}

private struct MissingPictureCard: View {
    let name: String
    let detail: String
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let card = PictureMetrics.missingCard(size)
        PictureProblem(name: name, why: detail)
            .frame(width: card.width, height: card.height)
            .background(.fill.quaternary, in: .rect(cornerRadius: Radius.content.points))
            .overlay(RoundedRectangle(cornerRadius: Radius.content.points).strokeBorder(.separator))
    }
}

/// The sizes a message's image takes, at a text size: Textual asks for
/// them away from the view that draws it.
enum PictureMetrics {
    /// `points` at the default text size, scaled as body text is at `size`.
    static func scaled(_ points: CGFloat, for size: DynamicTypeSize) -> CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(for: points, compatibleWith: traits(size))
    }

    /// A message image at its own size, no wider than the text and no
    /// taller than `messageMaxHeight`. `pixels` nil is the size while the
    /// header is unread: the landscape shape a loading tile uses, which
    /// is the closest reservation without inventing the picture's size.
    static func messageImage(pixels: CGSize?, proposal: ProposedViewSize, size: DynamicTypeSize) -> CGSize {
        let tallest = scaled(PictureLayout.messageMaxHeight.points, for: size)
        let aspect = pixels.map { $0.width / $0.height } ?? PictureLayout.placeholderWidthRatio
        let natural = pixels?.width ?? tallest * aspect
        var width = min(natural, tallest * aspect)
        if let proposed = proposal.width { width = min(width, proposed) }
        return CGSize(width: width, height: width / aspect)
    }

    /// The card a missing image shows: as wide as an iPhone's text column
    /// is at least, and tall enough for its two lines.
    static func missingCard(_ size: DynamicTypeSize) -> CGSize {
        let line = { (style: UIFont.TextStyle) in
            UIFont.preferredFont(forTextStyle: style, compatibleWith: traits(size)).lineHeight
        }
        return CGSize(
            width: PictureLayout.missingCardWidth.points,
            height: (PictureLayout.missingCardInset.points + line(.subheadline)
                + PictureLayout.missingLineGap.points + line(.footnote)
                + PictureLayout.missingCardInset.points).rounded(.up)
        )
    }

    private static func traits(_ size: DynamicTypeSize) -> UITraitCollection {
        UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
    }
}

/// What VoiceOver reads of the images a message names, which Textual draws
/// where it reaches none: each by its alt text, with why it can't show, and
/// opening it full screen.
// Textual: attachments draw in a Canvas, which neither VoiceOver nor a tap
// reaches; a tap reaches them through `PictureLink`.
struct PictureMentions: View {
    let pictures: Pictures
    let mentions: [Pictures.Mention]

    var body: some View {
        VStack(spacing: Space.joined.points) {
            ForEach(mentions, id: \.self) { mention in
                Color.clear
                    .frame(height: Stroke.hairline.points)
                    .accessibilityElement()
                    .accessibilityLabel(mention.name)
                    .accessibilityValue(value(mention.key))
                    .accessibilityAddTraits([.isImage, .isButton])
                    .accessibilityIdentifier("Picture")
                    .accessibilityAction { pictures.tapped(mention.key) }
            }
        }
    }

    private func value(_ key: PictureKey) -> String {
        switch pictures.outcomes[key] {
        case .shown?: ""
        case let .refused(why)?, let .unread(why)?: why
        case nil: "Loading"
        }
    }
}

// MARK: Style

/// rho-ui's message style (its `transcript.rs` `message_style` over GPUI
/// Kit's GitHub-like text view) in the app's colors: GitHub's blocks, with
/// the desktop's heading sizes, and code in the transcript's own boxes.
struct RhoMarkdownStyle: StructuredText.Style {
    let inlineStyle = InlineStyle()
        .code(.monospaced, .fontScale(MarkdownScale.inlineCode), .backgroundColor(Color(uiColor: .tertiarySystemFill)))
        .strong(.fontWeight(.semibold))
        .link(.foregroundColor(.rhoAccent))
    let headingStyle = RhoHeadingStyle()
    let paragraphStyle = RhoParagraphStyle()
    let blockQuoteStyle = RhoBlockQuoteStyle()
    let codeBlockStyle = RhoCodeBlockStyle()
    let listItemStyle = StructuredText.DefaultListItemStyle.default
    let unorderedListMarker = StructuredText.HierarchicalSymbolListMarker.hierarchical(.disc, .circle, .square)
    let orderedListMarker = StructuredText.DecimalListMarker.decimal
    let tableStyle = RhoTableStyle()
    let tableCellStyle = RhoTableCellStyle()
    let thematicBreakStyle = RhoThematicBreakStyle()
}

/// The desktop's heading sizes, which follow GitHub's a step larger below
/// `#` (rho-ui's `heading_scale`), semibold.
struct RhoHeadingStyle: StructuredText.HeadingStyle {
    private static let scales = MarkdownScale.headings

    func makeBody(configuration: Configuration) -> some View {
        let level = min(max(configuration.headingLevel, 1), 6)
        configuration.label
            .textual.fontScale(Self.scales[level - 1])
            .textual.lineSpacing(MarkdownLayout.headingLine)
            .textual.blockSpacing(MarkdownLayout.headingBlock)
            .fontWeight(.semibold)
            .foregroundStyle(level == 6 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .accessibilityAddTraits(.isHeader)
    }
}

/// A paragraph, as far from the next block as the transcript's rows are
/// apart.
struct RhoParagraphStyle: StructuredText.ParagraphStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textual.lineSpacing(MarkdownLayout.proseLine)
            .textual.blockSpacing(MarkdownLayout.proseBlock)
    }
}

/// A quote: GitHub's rule down its side, its text muted.
struct RhoBlockQuoteStyle: StructuredText.BlockQuoteStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.joined.points) {
            RoundedRectangle(cornerRadius: Radius.ruleEnd.points)
                .fill(.separator)
                .textual.frame(width: MarkdownLayout.quoteRuleWidth)
            configuration.label
                .foregroundStyle(.secondary)
                .textual.padding(.horizontal, MarkdownLayout.quoteInset)
        }
        .textual.blockSpacing(MarkdownLayout.proseBlock)
    }
}

/// Code, as the transcript's output boxes draw it: monospaced, a size
/// down, in a rounded box that scrolls sideways, with syntax colors; a
/// long press copies it. A ```mermaid fence shows as its code, as the
/// desktop shows a diagram it can't draw.
// rho-ui-core: diagrams. rho-ui draws a mermaid fence (pele in QuickJS,
// RaTeX, resvg: source and theme to SVG); once rho-ui-core does, the app
// shows its picture here.
struct RhoCodeBlockStyle: StructuredText.CodeBlockStyle {
    func makeBody(configuration: Configuration) -> some View {
        Overflow {
            configuration.label
                .textual.lineSpacing(MarkdownLayout.codeLine)
                .textual.fontScale(MarkdownScale.codeBlock)
                .fixedSize(horizontal: false, vertical: true)
                .monospaced()
                .scaledPadding(BoxLayout.inset)
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: Radius.content.points))
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { configuration.codeBlock.copyToPasteboard() }
        }
        .textual.blockSpacing(MarkdownLayout.proseBlock)
    }
}

/// A table as a native grouped-list card: no vertical rules, a semibold
/// header, rules between rows, tabular digits, and a faded trailing edge
/// where a wide table continues sideways.
struct RhoTableStyle: StructuredText.TableStyle {
    /// One at the default text size, growing with it so a wide table keeps
    /// columns readable at accessibility sizes by scrolling farther sideways.
    @ScaledMetric(relativeTo: .subheadline) private var textUnit: CGFloat = 1
    private static let rule = Stroke.hairline.points

    func makeBody(configuration: Configuration) -> some View {
        Overflow { state in
            let maxWidth = state.containerWidth.map { $0 * MarkdownScale.tableOverflowWidth * textUnit }
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: maxWidth, alignment: .leading)
                .textual.tableCellSpacing(horizontal: Space.joined.points, vertical: Space.joined.points)
                .textual.tableOverlay { layout in
                    Canvas { context, _ in
                        for row in layout.rowIndices.dropLast() {
                            let bounds = layout.rowBounds(row)
                            let rule = CGRect(x: bounds.minX, y: bounds.maxY, width: bounds.width, height: Self.rule)
                            context.fill(Path(rule), with: .color(Color(uiColor: .separator)))
                        }
                    }
                }
                .background(.fill.quaternary, in: .rect(cornerRadius: Radius.content.points))
        }
        .mask {
            HStack(spacing: Space.joined.points) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: TableLayout.overflowFadeWidth.points)
            }
        }
        .textual.blockSpacing(MarkdownLayout.proseBlock)
    }
}

struct RhoTableCellStyle: StructuredText.TableCellStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(configuration.row == 0 ? .semibold : .regular)
            .monospacedDigit()
            .scaledPadding(TableLayout.cellVerticalInset, edges: .vertical)
            .scaledPadding(TableLayout.cellHorizontalInset, edges: .horizontal)
            .textual.lineSpacing(MarkdownLayout.proseLine)
    }
}

struct RhoThematicBreakStyle: StructuredText.ThematicBreakStyle {
    func makeBody(configuration _: Configuration) -> some View {
        Divider()
            .textual.blockSpacing(MarkdownLayout.thematicBreakBlock)
    }
}
