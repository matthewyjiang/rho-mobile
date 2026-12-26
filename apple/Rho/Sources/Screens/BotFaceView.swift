import CoreGraphics
import RhoMobileCore
import SwiftUI

extension BotFace {
    static let all: [BotFace] = [.chat, .cat, .bunny, .cloud, .shield, .sprout]

    var displayName: String {
        switch self {
        case .chat: "Chat"
        case .cat: "Cat"
        case .bunny: "Bunny"
        case .cloud: "Cloud"
        case .shield: "Shield"
        case .sprout: "Sprout"
        }
    }
}

/// Converts a straight-RGBA8 `MascotFrame` from `RhoMobileCore` into a `CGImage`.
enum MascotImage {
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()

    static func cgImage(from frame: MascotFrame) -> CGImage? {
        let width = Int(frame.width)
        let height = Int(frame.height)
        guard width > 0, height > 0 else { return nil }
        let bytesPerRow = width * 4
        guard frame.rgba.count == bytesPerRow * height else { return nil }
        guard let provider = CGDataProvider(data: frame.rgba as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

/// Caches static still frames for `BotFaceIcon` so list rows and picker cells
/// don't re-rasterize on every SwiftUI body pass.
@MainActor
private enum StillFaceCache {
    struct Key: Hashable {
        let face: BotFace
        let pixelSide: UInt32
    }

    private static var images: [Key: CGImage] = [:]

    static func image(for face: BotFace, pixelSide: UInt32) -> CGImage? {
        let key = Key(face: face, pixelSide: pixelSide)
        if let cached = images[key] { return cached }
        guard let image = MascotImage.cgImage(from: botFaceStill(face: face, pixelSide: pixelSide)) else {
            return nil
        }
        images[key] = image
        return image
    }
}

/// Static raster of a bot's face, scaled with text.
struct BotFaceIcon: View {
    let face: BotFace
    let size: LayoutLength
    @Environment(\.displayScale) private var displayScale
    @ScaledLayout private var layout

    var body: some View {
        let side = layout[size]
        let pixelSide = UInt32(max(1, Int((side * displayScale).rounded())))
        Group {
            if let image = StillFaceCache.image(for: face, pixelSide: pixelSide) {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .interpolation(.high)
            } else {
                Color.clear
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// Animated flat mascot face backed by `MascotAnimator` at ~30 fps.
/// Isolated as a leaf view so ticking never rebuilds a parent list or transcript.
struct AnimatedBotFace: View {
    let face: BotFace
    let size: LayoutLength
    /// True when the user is typing / idle; false while the bot is working.
    let typing: Bool
    /// Non-nil in mockups to freeze a deterministic pose for screenshots.
    let frozenClock: Date?

    @State private var animator = MascotAnimator()
    @State private var started = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @ScaledLayout private var layout

    /// ~30 fps, matching rho-ui's `bot_face::TICK`.
    private static let tickInterval: TimeInterval = 1.0 / 30.0

    var body: some View {
        let side = layout[size]
        let pixelSide = UInt32(max(1, Int((side * displayScale).rounded())))
        if reduceMotion || frozenClock != nil {
            frameImage(elapsed: 0, pixelSide: pixelSide, reducedMotion: true, side: side)
        } else {
            TimelineView(.periodic(from: started, by: Self.tickInterval)) { context in
                let elapsed = max(0, context.date.timeIntervalSince(started))
                frameImage(elapsed: elapsed, pixelSide: pixelSide, reducedMotion: false, side: side)
            }
        }
    }

    @ViewBuilder
    private func frameImage(elapsed: Double, pixelSide: UInt32, reducedMotion: Bool, side: CGFloat) -> some View {
        let frame = animator.frame(
            face: face,
            elapsedSecs: elapsed,
            typing: typing,
            pixelSide: pixelSide,
            reducedMotion: reducedMotion
        )
        Group {
            if let image = MascotImage.cgImage(from: frame) {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .interpolation(.high)
            } else {
                Color.clear
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}
