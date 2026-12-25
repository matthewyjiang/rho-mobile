import CryptoKit
import ImageIO
import RhoMobileCore
import SwiftUI

/// An image of a session, as a row names it (the core's `ImageRef`).
struct PictureKey: Hashable, Sendable {
    let session: SessionKey
    let image: ImageRef
}

private extension ImageRef {
    /// The transcript entry whose image it is; none for a surface's, which
    /// its hash tells from any other.
    var entry: UInt32? {
        switch self {
        case let .held(entry, _, _, _), let .file(entry, _): entry
        case .surface: nil
        }
    }
}

/// The images the transcript shows, fetched from the core as a row or a
/// message's text asks for each, and decoded once to at most
/// `thumbnailPixels` a side, never at full size. What was decoded stays in
/// a cache that keeps to `cacheBytes` and lets go under memory pressure;
/// why one couldn't be shown is kept until it is read again: a tap on it,
/// or the end of its session's turn, which may have written it. The full
/// screen view decodes its image larger, and lets go of it on close.
@MainActor @Observable
final class Pictures {
    /// What a picture's fetch came to.
    enum Load: Sendable {
        case shown(Thumbnail)
        /// It can't be shown, and why (the core's `ImageError.Refused`).
        case refused(String)
        /// It couldn't be fetched yet, and why: fetched again on a tap or
        /// when its turn ends (`ImageError.Unread`).
        case unread(String)
    }

    /// What a message image needs to size itself once: the decoded picture,
    /// its header size while it decodes, or why it can't show.
    enum Prepared: Sendable {
        case shown(Thumbnail)
        case sized(CGSize)
        case refused(String)
        case unread(String)
    }

    /// How a picture's last fetch went, without the picture: what VoiceOver
    /// says of it.
    enum Outcome: Hashable {
        case shown(Data)
        case refused(String)
        case unread(String)
    }

    /// A picture a message's text names, with what it calls it: its alt
    /// text, or its address.
    struct Mention: Hashable {
        let key: PictureKey
        let name: String
    }

    /// The picture that shows full screen, if one does.
    var viewing: Viewing?
    /// How many times each session's unread pictures were asked for again:
    /// its texts read theirs again when it changes.
    private(set) var retries: [SessionKey: Int] = [:]
    /// How each picture's last fetch went; none while it is fetched.
    private(set) var outcomes: [PictureKey: Outcome] = [:]
    /// Each picture's own size, once its header has been read: the
    /// transcript lays a message image out at this size while it decodes.
    private(set) var pixels: [PictureKey: CGSize] = [:]
    /// The pictures messages' texts name, in the order they were asked for.
    private(set) var mentions: [Mention] = []

    @ObservationIgnored private let fetch: @Sendable (PictureKey) async throws -> Data
    @ObservationIgnored private let thumbnails: ThumbnailCache
    @ObservationIgnored private var loading: [PictureKey: Task<Load, Never>] = [:]
    @ObservationIgnored private var preparedWaiters: [PictureKey: [UUID: CheckedContinuation<Prepared?, Never>]] = [:]

    /// The longest side a picture is decoded to in the transcript: the
    /// widest iPhone's screen in pixels (440 pt at 3x), so it is sharp at
    /// any width the transcript gives it.
    nonisolated static let thumbnailPixels = 1320
    /// The longest side the full screen view decodes to: rho-ui's
    /// `MAX_SIDE`, what rho's own `read_file` decodes.
    nonisolated static let fullPixels = 4096
    /// The most the cache keeps decoded.
    static let cacheBytes = 96 << 20

    /// Pictures whose bytes `fetch` gives: the client's
    /// (`Client.image`), or the mockups' fixtures.
    init(fetch: @escaping @Sendable (PictureKey) async throws -> Data) {
        self.fetch = fetch
        let thumbnails = ThumbnailCache(limit: Self.cacheBytes)
        thumbnails.emptyUnderMemoryPressure()
        self.thumbnails = thumbnails
    }

    /// The picture `key` names, `name` for one a message names, fetched
    /// and decoded the first time it is asked for, or again once it was
    /// unread and asked for again.
    func load(_ key: PictureKey, name: String? = nil) async -> Load {
        if let name, !mentions.contains(where: { $0.key == key }) {
            mentions.append(Mention(key: key, name: name))
        }
        if let shown = thumbnails.object(forKey: KeyBox(key)) {
            pixels[key] = shown.thumbnail.pixels
            outcomes[key] = .shown(shown.thumbnail.fingerprint)
            return .shown(shown.thumbnail)
        }
        switch outcomes[key] {
        case let .refused(why)?: return .refused(why)
        case let .unread(why)?: return .unread(why)
        case .shown?, nil: break
        }
        return await startLoad(key).value
    }

    /// Waits until `key` has a decoded picture, a header size, or a failure,
    /// starting the fetch if needed. Throws `CancellationError` if cancelled
    /// or forgotten while waiting.
    func prepare(_ key: PictureKey, name: String) async throws -> Prepared {
        if !mentions.contains(where: { $0.key == key }) {
            mentions.append(Mention(key: key, name: name))
        }
        if let shown = thumbnails.object(forKey: KeyBox(key)) {
            pixels[key] = shown.thumbnail.pixels
            outcomes[key] = .shown(shown.thumbnail.fingerprint)
            return .shown(shown.thumbnail)
        }
        switch outcomes[key] {
        case let .refused(why)?: return .refused(why)
        case let .unread(why)?: return .unread(why)
        case .shown?, nil: break
        }
        _ = startLoad(key)
        if let size = pixels[key] {
            return .sized(size)
        }
        try Task.checkCancellation()
        let id = UUID()
        let prepared: Prepared? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: nil)
                } else {
                    preparedWaiters[key, default: [:]][id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.cancelPreparedWaiter(key: key, id: id)
            }
        }
        guard let prepared else { throw CancellationError() }
        return prepared
    }

    private func startLoad(_ key: PictureKey) -> Task<Load, Never> {
        if let task = loading[key] { return task }
        let fetch = fetch
        let task = Task {
            let load = await Self.read(key, fetch: fetch) { size in
                guard !Task.isCancelled else { return }
                self.pixels[key] = size
                self.resumePreparedWaiters(for: key, with: .sized(size))
            }
            // An entry that went while it read is forgotten, not cached
            // under the entry that may take its place.
            guard !Task.isCancelled else {
                self.resumePreparedWaiters(for: key, with: nil)
                return load
            }
            self.loading[key] = nil
            switch load {
            case let .shown(thumbnail):
                self.pixels[key] = thumbnail.pixels
                self.thumbnails.setObject(ThumbnailBox(thumbnail), forKey: KeyBox(key), cost: thumbnail.cost)
                self.outcomes[key] = .shown(thumbnail.fingerprint)
                self.resumePreparedWaiters(for: key, with: .shown(thumbnail))
            case let .refused(why):
                self.pixels[key] = nil
                self.outcomes[key] = .refused(why)
                self.resumePreparedWaiters(for: key, with: .refused(why))
            case let .unread(why):
                self.pixels[key] = nil
                self.outcomes[key] = .unread(why)
                self.resumePreparedWaiters(for: key, with: .unread(why))
            }
            return load
        }
        loading[key] = task
        return task
    }

    private func resumePreparedWaiters(for key: PictureKey, with prepared: Prepared?) {
        guard let waiters = preparedWaiters.removeValue(forKey: key) else { return }
        for waiter in waiters.values {
            waiter.resume(returning: prepared)
        }
    }

    private func cancelPreparedWaiter(key: PictureKey, id: UUID) {
        guard let waiter = preparedWaiters[key]?.removeValue(forKey: id) else { return }
        if preparedWaiters[key]?.isEmpty == true {
            preparedWaiters[key] = nil
        }
        waiter.resume(returning: nil)
    }

    /// The decoded picture `key` names, if it is in the cache.
    func cached(_ key: PictureKey) -> Thumbnail? {
        thumbnails.object(forKey: KeyBox(key))?.thumbnail
    }

    /// The picture `key` names, decoded large for the full screen view; nil
    /// if it can't be fetched now, or the file changed since the transcript
    /// read it, which would be another picture under this one's caption.
    func full(_ key: PictureKey) async -> CGImage? {
        guard case let .shown(fingerprint) = outcomes[key], let data = try? await fetch(key) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            guard Data(SHA256.hash(data: data)) == fingerprint else { return nil }
            return Self.decode(data, fitting: Self.fullPixels)?.image
        }.value
    }

    /// What a tap on picture `key`, called `name` unless a text named it,
    /// does: a shown one opens full screen, and one that couldn't be
    /// fetched is fetched again.
    func tapped(_ key: PictureKey, name: String = "Image") {
        switch outcomes[key] {
        case .shown?:
            viewing = Viewing(key: key, name: mentions.first { $0.key == key }?.name ?? name)
        case .unread?:
            outcomes[key] = nil
            retries[key.session, default: 0] += 1
        case .refused?, nil:
            break
        }
    }

    /// The pictures message `entry` of `session` names.
    func mentioned(in session: SessionKey, entry: UInt32) -> [Mention] {
        mentions.filter { mention in
            guard mention.key.session == session, case let .file(at, _) = mention.key.image else { return false }
            return at == entry
        }
    }

    /// Fetches again every picture of `session` that couldn't be fetched,
    /// as when a turn that may have written it ended.
    func retryUnread(in session: SessionKey) {
        let unread = outcomes.keys.filter { key in
            if key.session == session, case .unread = outcomes[key] { true } else { false }
        }
        guard !unread.isEmpty else { return }
        for key in unread { outcomes[key] = nil }
        retries[session, default: 0] += 1
    }

    /// Forgets what entries from `entry` on showed, which went or moved:
    /// their decoded pictures too, since another entry may take the same
    /// place and file name. Reads of them under way are cancelled.
    func forgetEntries(in session: SessionKey, from entry: UInt32) {
        let gone = { (key: PictureKey) in
            key.session == session && key.image.entry.map { $0 >= entry } == true
        }
        var forgot = false
        for key in outcomes.keys.filter(gone) {
            thumbnails.removeObject(forKey: KeyBox(key))
            outcomes[key] = nil
            pixels[key] = nil
            forgot = true
        }
        for key in loading.keys.filter(gone) {
            loading[key]?.cancel()
            loading[key] = nil
            thumbnails.removeObject(forKey: KeyBox(key))
            pixels[key] = nil
            forgot = true
        }
        for key in preparedWaiters.keys.filter(gone) {
            resumePreparedWaiters(for: key, with: nil)
            forgot = true
        }
        let before = mentions.count
        mentions.removeAll { mention in gone(mention.key) }
        forgot = forgot || mentions.count != before
        if let shown = viewing, gone(shown.key) {
            viewing = nil
            forgot = true
        }
        // What still shows one of them reads it again.
        if forgot { retries[session, default: 0] += 1 }
    }

    /// Forgets session `session`'s pictures but those decoded, as when no
    /// screen shows it.
    func forget(_ session: SessionKey) {
        outcomes = outcomes.filter { $0.key.session != session }
        pixels = pixels.filter { $0.key.session != session }
        for key in loading.keys.filter({ $0.session == session }) {
            loading[key]?.cancel()
            loading[key] = nil
        }
        for key in preparedWaiters.keys.filter({ $0.session == session }) {
            resumePreparedWaiters(for: key, with: nil)
        }
        mentions.removeAll { $0.key.session == session }
        if viewing?.key.session == session { viewing = nil }
        retries[session] = nil
    }

    /// What `key` names as fetched now: decoded, or why not. `sized` is
    /// called with the picture's own size as soon as the header is read,
    /// before the thumbnail is decoded.
    nonisolated private static func read(
        _ key: PictureKey, fetch: @Sendable (PictureKey) async throws -> Data,
        sized: @escaping @MainActor (CGSize) -> Void
    ) async -> Load {
        let data: Data
        do {
            data = try await fetch(key)
        } catch let ImageError.Refused(message) {
            return .refused(message)
        } catch let ImageError.Unread(message) {
            return .unread(message)
        } catch {
            return .unread(error.localizedDescription)
        }
        if let size = pixelSize(data) { await sized(size) }
        let decoded = await Task.detached(priority: .userInitiated) {
            Self.decode(data, fitting: Self.thumbnailPixels)
        }.value
        return decoded.map(Load.shown) ?? .refused("It isn't an image this app shows.")
    }

    /// The upright pixel size `data` declares, or nil if it isn't an image
    /// this app reads. ImageIO reads the header without decoding the bitmap.
    nonisolated static func pixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        // Turned a quarter, by its orientation, its sides swap.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let turned = (5 ... 8).contains(orientation)
        return CGSize(width: turned ? height : width, height: turned ? width : height)
    }

    /// `data` decoded by ImageIO's thumbnailing, which reads only as much
    /// of the image as a picture of at most `pixels` a side needs, never
    /// the whole of a large one: turned as its EXIF says, and never
    /// larger than it is.
    nonisolated static func decode(_ data: Data, fitting pixels: Int) -> Thumbnail? {
        guard let size = pixelSize(data),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(pixels, max(Int(size.width), Int(size.height))),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return Thumbnail(
            image: image,
            pixels: size,
            fingerprint: Data(SHA256.hash(data: data))
        )
    }
}

/// A picture decoded to the size it shows, with the size it is.
struct Thumbnail: @unchecked Sendable {
    // CGImage is immutable, and safe to share across threads.
    let image: CGImage
    /// Its own size, in pixels, upright: what its shown size and its shape
    /// come from.
    let pixels: CGSize

    var aspect: CGFloat { pixels.width / pixels.height }

    /// The bytes it was decoded from, as a digest, so a changed file never
    /// replaces it full screen.
    let fingerprint: Data

    /// What it takes decoded, for the cache.
    var cost: Int { image.bytesPerRow * image.height }
}

/// The picture that shows full screen.
struct Viewing: Identifiable, Hashable {
    let key: PictureKey
    /// Its alt text, or what it is.
    let name: String

    var id: PictureKey { key }
}

/// The decoded thumbnails, bounded by cost and emptied when the system
/// asks for memory back. `NSCache` is thread-safe, as its documentation
/// says, so this box may cross the fetch and decode tasks.
private final class ThumbnailCache: @unchecked Sendable {
    private let cache = NSCache<KeyBox, ThumbnailBox>()
    private var memoryWarning: NSObjectProtocol?

    init(limit: Int) {
        cache.totalCostLimit = limit
    }

    func emptyUnderMemoryPressure() {
        memoryWarning = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }

    deinit {
        if let memoryWarning {
            NotificationCenter.default.removeObserver(memoryWarning)
        }
    }

    func object(forKey key: KeyBox) -> ThumbnailBox? { cache.object(forKey: key) }

    func setObject(_ object: ThumbnailBox, forKey key: KeyBox, cost: Int) {
        cache.setObject(object, forKey: key, cost: cost)
    }

    func removeObject(forKey key: KeyBox) {
        cache.removeObject(forKey: key)
    }
}

/// `PictureKey` as `NSCache` keys its objects.
private final class KeyBox: NSObject {
    let key: PictureKey

    init(_ key: PictureKey) { self.key = key }

    override var hash: Int { key.hashValue }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? KeyBox)?.key == key
    }
}

private final class ThumbnailBox {
    let thumbnail: Thumbnail

    init(_ thumbnail: Thumbnail) { self.thumbnail = thumbnail }
}

/// Where a session's pictures come from: the store's `Pictures`, for the
/// session the transcript shows. None outside a transcript, where text
/// shows no pictures.
struct PictureSource: Equatable {
    let pictures: Pictures
    let session: SessionKey

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pictures === rhs.pictures && lhs.session == rhs.session
    }

    func key(_ image: ImageRef) -> PictureKey { PictureKey(session: session, image: image) }
}

extension EnvironmentValues {
    @Entry var pictureSource: PictureSource?
}

// MARK: Pictures an entry holds

/// The images an entry holds, a prompt's attachments or what a tool call
/// returned, as rho-ui's desktop draws them: tiles of one height in a row,
/// each opening full screen on a tap.
struct PictureTiles: View {
    let images: [ImageRef]
    /// What each is to VoiceOver.
    let label: String
    var alignment: HorizontalAlignment = .leading
    @Environment(\.pictureSource) private var source
    /// Whether the row has shown in the transcript's scroll view; its
    /// pictures aren't fetched below the screen.
    @State private var inView = false

    var body: some View {
        if let source, !images.isEmpty {
            VStack {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(images, id: \.self) { image in
                            PictureTile(key: source.key(image), label: label, pictures: source.pictures, loadImage: inView)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
            .fixedSize(horizontal: false, vertical: true)
            .onScrollVisibilityChange(threshold: 0.01) { visible in
                if visible { inView = true }
            }
        }
    }
}

/// One tile: the picture at the tiles' height, its shape kept; while it is
/// fetched, a placeholder of the shape most screenshots have; and in its
/// place, why it can't show.
private struct PictureTile: View {
    let key: PictureKey
    let label: String
    let pictures: Pictures
    /// Whether its row has come into view, so its picture may fetch.
    let loadImage: Bool
    @State private var load: Pictures.Load?
    @ScaledLayout(relativeTo: .body) private var layout

    var body: some View {
        let height = layout[PictureLayout.tileHeight]
        // The header's size, once read, is the size the decoded tile will
        // take: a short image is shorter than the tiles' height.
        let pixels = pictures.cached(key)?.pixels ?? pictures.pixels[key]
        let drawn = pixels.map { min(height, $0.height) } ?? height
        let aspect = pixels.map { $0.width / $0.height } ?? PictureLayout.placeholderWidthRatio
        Button {
            pictures.tapped(key, name: label)
        } label: {
            switch load {
            case let .shown(thumbnail)?:
                Image(decorative: thumbnail.image, scale: 1)
                    .resizable()
                    .aspectRatio(thumbnail.aspect, contentMode: .fit)
                    .frame(height: min(height, thumbnail.pixels.height))
                    .clipShape(.rect(cornerRadius: Radius.content.points))
                    .overlay(RoundedRectangle(cornerRadius: Radius.content.points).strokeBorder(.separator))
            case let .refused(why)?, let .unread(why)?:
                PictureProblem(name: label, why: why)
                    .frame(width: height * PictureLayout.placeholderWidthRatio, height: height)
                    .background(.fill.quaternary, in: .rect(cornerRadius: Radius.content.points))
            case nil:
                RoundedRectangle(cornerRadius: Radius.content.points)
                    .fill(.fill.quaternary)
                    .frame(width: drawn * aspect, height: drawn)
                    .overlay { ProgressView() }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(.isImage)
        .task(id: TaskID(key: key, retries: pictures.retries[key.session] ?? 0, loadImage: loadImage)) {
            if loadImage { load = await pictures.load(key) }
        }
    }

    private var accessibilityValue: String {
        switch load {
        case .shown?: ""
        case let .refused(why)?, let .unread(why)?: why
        case nil: "Loading"
        }
    }

    /// What reads the tile again: its picture, or the session's pictures
    /// asked for again.
    private struct TaskID: Hashable {
        let key: PictureKey
        let retries: Int
        let loadImage: Bool
    }
}

/// A picture that can't be shown: its name and why, under rho-ui's
/// "image off" icon.
struct PictureProblem: View {
    let name: String
    let why: String
    @ScaledLayout private var layout

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: layout[Row.glyphText]) {
            Image(systemName: "photo.badge.exclamationmark")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: layout[Row.detail]) {
                Text(name)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(why)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(PictureLayout.missingCardInset.points)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: Full screen

/// A picture full screen, decoded large: pinch or double-tap to zoom, drag
/// to pan, Close to go back. It shows the transcript's decode at once, and
/// the larger one once it is in.
struct PictureViewer: View {
    private let name: String
    private let initial: CGImage?
    private let load: @MainActor () async -> CGImage?

    init(viewing: Viewing, pictures: Pictures) {
        name = viewing.name
        initial = pictures.cached(viewing.key)?.image
        load = { await pictures.full(viewing.key) }
    }

    init(name: String, preview: CGImage, data: Data) {
        self.name = name
        initial = preview
        load = {
            await Task.detached(priority: .userInitiated) {
                Pictures.decode(data, fitting: Pictures.fullPixels)?.image
            }.value
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var full: CGImage?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image = full ?? initial {
                    ZoomableImage(image: image)
                        .ignoresSafeArea()
                        .accessibilityElement()
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(.isImage)
                        .accessibilityIdentifier("Full screen picture")
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .task { full = await load() }
    }
}

/// An image in a scroll view that zooms it: UIKit's own pinch, pan and
/// bounce, which SwiftUI's scroll view doesn't offer, and a double tap that
/// zooms to where it lands and back.
private struct ZoomableImage: UIViewRepresentable {
    let image: CGImage

    func makeUIView(context _: Context) -> ZoomView { ZoomView() }

    func updateUIView(_ view: ZoomView, context _: Context) { view.show(image) }
}

private final class ZoomView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var shown: CGImage?

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 8
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not from a storyboard") }

    func show(_ image: CGImage) {
        guard image !== shown else { return }
        shown = image
        imageView.image = UIImage(cgImage: image)
        setZoomScale(1, animated: false)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Unzoomed, the image fits the screen; zoomed, it keeps its frame.
        if zoomScale == minimumZoomScale, let image = imageView.image, image.size.width > 0, image.size.height > 0 {
            let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
            let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            imageView.frame = CGRect(origin: .zero, size: fitted)
            contentSize = fitted
        }
        center()
    }

    func viewForZooming(in _: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_: UIScrollView) { center() }

    /// Centers the image while it is smaller than the screen.
    private func center() {
        let x = max(0, (bounds.width - contentSize.width) / 2)
        let y = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let at = tap.location(in: imageView)
            let scale: CGFloat = 3
            let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
            // layout: centering the zoom rectangle on the tap halves its size
            zoom(to: CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}
