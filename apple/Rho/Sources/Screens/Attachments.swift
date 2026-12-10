import ImageIO
import PhotosUI
import RhoMobileCore
import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// What one picked attachment sends, kept in a Sendable form while it is
/// read and compressed away from the main actor.
enum PendingPayload: Sendable {
    case image(bytes: Data, mimeType: String)
    case resource(uri: String, text: String)

    var outgoing: OutgoingAttachment {
        switch self {
        case let .image(bytes, mimeType): .image(bytes: bytes, mimeType: mimeType)
        case let .resource(uri, text): .resource(uri: uri, text: text)
        }
    }

    /// What the daemon's message limit counts of it once encoded.
    var encodedBytes: Int {
        switch self {
        case let .image(bytes, _): Int(encodedImageBytes(bytes: UInt64(bytes.count)))
        case let .resource(_, text): text.utf8.count
        }
    }
}

/// One attachment prepared for, or already in, the composer.
struct PendingAttachment: Identifiable, Equatable, Sendable {
    let id = UUID()
    let name: String
    let payload: PendingPayload
    let preview: Data?

    var outgoing: OutgoingAttachment { payload.outgoing }
    var encodedBytes: Int { payload.encodedBytes }

    static func == (one: Self, other: Self) -> Bool { one.id == other.id }
}

/// Why a picked file or image can't be attached, in one line.
struct AttachmentFailure: LocalizedError, Sendable {
    let message: String

    var errorDescription: String? { message }
}

/// Reads and compresses attachments. All of it is nonisolated: callers run
/// it away from the main actor.
enum AttachmentPreparation {
    /// `data` as an image the daemon takes, converting or compressing it
    /// to `limit` bytes as needed.
    static func image(_ data: Data, named name: String, limit: UInt64) throws -> PendingAttachment {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw AttachmentFailure(message: "\(name) couldn't be read as an image") }
        let limit = Int(limit)
        if let mimeType = supportedImageType(type), data.count <= limit {
            return PendingAttachment(
                name: name,
                payload: .image(bytes: data, mimeType: mimeType),
                preview: data
            )
        }
        guard let compressed = jpeg(source, width: width, height: height, limit: limit) else {
            throw AttachmentFailure(message: "\(name) is too large to send")
        }
        return PendingAttachment(
            name: name,
            payload: .image(bytes: compressed, mimeType: "image/jpeg"),
            preview: compressed
        )
    }

    /// `url` as rho-ui's desktop attaches one: an image as an image, or a
    /// whole UTF-8 text file as a resource. Other files say why they can't
    /// go rather than being linked, since the daemon can't read the phone's
    /// filesystem.
    static func file(_ url: URL, imageLimit: UInt64, resourceLimit: UInt64) throws -> PendingAttachment {
        let name = url.lastPathComponent.isEmpty ? "File" : url.lastPathComponent
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw AttachmentFailure(message: "\(name) couldn't be read")
        }
        if let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
           let type = CGImageSourceGetType(source) as String?,
           UTType(type)?.conforms(to: .image) == true
        {
            return try image(data, named: name, limit: imageLimit)
        }
        guard data.count <= Int(resourceLimit) else {
            throw AttachmentFailure(
                message: "\(name) is \(attachmentByteCount(data.count)), over the \(attachmentByteCount(Int(resourceLimit))) a text file sends"
            )
        }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw AttachmentFailure(message: "\(name) isn't a text file")
        }
        return PendingAttachment(
            name: name,
            payload: .resource(uri: url.absoluteString, text: text),
            preview: nil
        )
    }

    /// A UIImage's PNG bytes upright: PNG carries no orientation for
    /// ImageIO's transform to apply while it is compressed.
    static func png(_ image: UIImage) throws -> Data {
        let upright: UIImage
        if image.imageOrientation == .up {
            upright = image
        } else {
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                image.draw(at: .zero)
            }
        }
        guard let data = upright.pngData() else {
            throw AttachmentFailure(message: "The photo couldn't be read")
        }
        return data
    }

    /// The MIME types rho takes, by the image data's uniform type.
    private static func supportedImageType(_ type: String) -> String? {
        guard let uniform = UTType(type) else { return nil }
        if uniform.conforms(to: .png) { return "image/png" }
        if uniform.conforms(to: .jpeg) { return "image/jpeg" }
        if uniform.conforms(to: .gif) { return "image/gif" }
        if uniform.conforms(to: .webP) { return "image/webp" }
        return nil
    }

    /// JPEG bytes of `source` within `limit`, halving its longest side
    /// until one fits. The smallest try still refuses rather than sending
    /// a picture too small to use.
    private static func jpeg(_ source: CGImageSource, width: Int, height: Int, limit: Int) -> Data? {
        var longest = min(4096, max(width, height))
        while longest >= 256 {
            guard let image = thumbnail(source, longest: longest) else { return nil }
            for quality in [0.85, 0.65, 0.45] {
                if let data = jpeg(image, quality: quality), data.count <= limit { return data }
            }
            longest /= 2
        }
        return nil
    }

    private static func thumbnail(_ source: CGImageSource, longest: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longest,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

/// Byte counts in the binary units the core's attachment errors write.
func attachmentByteCount(_ count: Int) -> String {
    byteCount(bytes: UInt64(count))
}

/// A UIImage across actor boundaries. One is immutable after the picker or
/// pasteboard hands it over.
private struct SendableImage: @unchecked Sendable {
    let image: UIImage
}

/// The composer's picked attachments and picker state. Photos, files,
/// camera photos and pasted images are read and compressed away from the
/// main actor, then kept here until sent or removed.
@MainActor @Observable
final class ComposerAttachments {
    var items: [PendingAttachment] = []
    /// Why the last picked attachment couldn't join, in one line.
    var problem: String?
    var pickingPhotos = false
    var pickingFiles = false
    var takingPhoto = false
    var photoSelection: [PhotosPickerItem] = []
    private(set) var loading = 0
    /// The batch of picks being read. A runtime refusal invalidates what
    /// was underway, so it can't join after what it would go with is gone.
    private var generation = 0

    let limits = attachmentLimits()

    init(items: [PendingAttachment] = [], problem: String? = nil) {
        self.items = items
        self.problem = problem
    }

    /// The attachments in send order, as the core takes them.
    var outgoing: [OutgoingAttachment] { items.map(\.outgoing) }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    /// Removes the attachments a successful send took, leaving ones added
    /// while it was on the wire.
    func removeSent(_ sent: [PendingAttachment]) {
        let ids = Set(sent.map(\.id))
        items.removeAll { ids.contains($0.id) }
        problem = nil
    }

    /// Takes every attachment off because the session's runtime takes text
    /// alone, saying why when any were here or on their way.
    func refuseAll(because reason: String) {
        generation += 1
        guard !items.isEmpty || loading > 0 else { return }
        items.removeAll()
        problem = "Took off the attachments: \(reason.trimmingCharacters(in: CharacterSet(charactersIn: ".")))."
    }

    /// Loads the Photos selection, one after another so memory use stays
    /// near one image at a time.
    func loadPhotos() {
        let selection = photoSelection
        photoSelection = []
        guard !selection.isEmpty else { return }
        loading += 1
        let limit = limits.imageBytes
        let generation = self.generation
        Task {
            var prepared: [PendingAttachment] = []
            var failures: [String] = []
            for item in selection {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw AttachmentFailure(message: "The photo couldn't be read")
                    }
                    let attachment = try await Task.detached(priority: .userInitiated) {
                        try AttachmentPreparation.image(data, named: "Photo", limit: limit)
                    }.value
                    prepared.append(attachment)
                } catch let failure as AttachmentFailure {
                    failures.append(failure.message)
                } catch {
                    failures.append("The photo couldn't be read")
                }
            }
            finish(prepared, failures: failures, generation: generation)
        }
    }

    /// Reads files picked in the Files picker or pasted as file URLs.
    func loadFiles(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        loading += 1
        let imageLimit = limits.imageBytes
        let resourceLimit = limits.resourceTextBytes
        let generation = self.generation
        Task {
            var prepared: [PendingAttachment] = []
            var failures: [String] = []
            for url in files {
                do {
                    let attachment = try await Task.detached(priority: .userInitiated) {
                        try AttachmentPreparation.file(url, imageLimit: imageLimit, resourceLimit: resourceLimit)
                    }.value
                    prepared.append(attachment)
                } catch let failure as AttachmentFailure {
                    failures.append(failure.message)
                } catch {
                    failures.append("\(url.lastPathComponent) couldn't be read")
                }
            }
            finish(prepared, failures: failures, generation: generation)
        }
    }

    /// Attaches a photo just taken.
    func tookPhoto(_ image: UIImage) {
        loadImages([image], named: "Photo")
    }

    /// Attaches what the system's paste control hands over: files first,
    /// then images, as rho-ui's paste does. Copied text stays ordinary text
    /// field paste.
    func loadPasted(_ providers: [NSItemProvider]) {
        loading += 1
        let generation = self.generation
        Task {
            var files: [URL] = []
            var images: [UIImage] = []
            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                   let url = await Self.pastedURL(from: provider)
                {
                    files.append(url)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
                          let image = await Self.pastedImage(from: provider)
                {
                    images.append(image)
                }
            }
            loading -= 1
            guard generation == self.generation else { return }
            if !files.isEmpty {
                loadFiles(files)
            } else if !images.isEmpty {
                loadImages(images, named: "Pasted image")
            } else {
                problem = "Nothing copied can be attached"
            }
        }
    }

    /// A pasted file reference. Some sources hand the system control a URL
    /// object; others carry `public.file-url` as its data representation.
    private static func pastedURL(from provider: NSItemProvider) async -> URL? {
        if let url = await pastedURLObject(from: provider), url.isFileURL { return url }
        guard let data = await pastedURLData(from: provider),
              let url = URL(dataRepresentation: data, relativeTo: nil),
              url.isFileURL
        else { return nil }
        return url
    }

    private static func pastedURLObject(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url)
            }
        }
    }

    private static func pastedURLData(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func pastedImage(from provider: NSItemProvider) async -> UIImage? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: UIImage.self) { image, _ in
                continuation.resume(returning: image as? UIImage)
            }
        }
    }

    private func loadImages(_ images: [UIImage], named name: String) {
        loading += 1
        let limit = limits.imageBytes
        let sendable = images.map(SendableImage.init(image:))
        let generation = self.generation
        Task {
            var prepared: [PendingAttachment] = []
            var failures: [String] = []
            for image in sendable {
                do {
                    let attachment = try await Task.detached(priority: .userInitiated) {
                        let data = try AttachmentPreparation.png(image.image)
                        return try AttachmentPreparation.image(data, named: name, limit: limit)
                    }.value
                    prepared.append(attachment)
                } catch let failure as AttachmentFailure {
                    failures.append(failure.message)
                } catch {
                    failures.append("\(name) couldn't be read")
                }
            }
            finish(prepared, failures: failures, generation: generation)
        }
    }

    /// Places what loaded, refusing only what would carry the message over
    /// the daemon's total limit.
    private func finish(_ prepared: [PendingAttachment], failures: [String], generation: Int) {
        loading -= 1
        guard generation == self.generation else { return }
        var refusals = failures
        for attachment in prepared {
            if let refusal = place(attachment) { refusals.append(refusal) }
        }
        problem = refusals.isEmpty ? nil : refusals.joined(separator: "\n")
    }

    private func place(_ prepared: PendingAttachment) -> String? {
        let total = items.reduce(0) { $0 + $1.encodedBytes } + prepared.payload.encodedBytes
        guard total <= Int(limits.promptBytes) else {
            return "The message is \(attachmentByteCount(total)) encoded, over the \(attachmentByteCount(Int(limits.promptBytes))) the daemon reads in one message; send fewer or smaller attachments"
        }
        items.append(prepared)
        return nil
    }
}
