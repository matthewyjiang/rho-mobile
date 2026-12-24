import SwiftUI
import UIKit
import XCTest
@testable import rho

/// Mounts every mockup screen state in one app launch to catch broken views,
/// layout crashes, and blank screens without XCUITest launch overhead.
@MainActor
final class MockupScreenTests: XCTestCase {
    private static let keyMockupIDs = [
        "01-pair-used",
        "02-machines-states",
        "03-list",
        "04-session-streaming",
        "04-session-done",
        "05-approval",
        "06-questions-multi",
        "07-devices",
        "09-session-reconnecting",
        "10-agents-lead",
        "10-pictures",
        "11-markdown",
        "11-new-session-set-up",
        "12-table-wide",
        "13-settings",
        "14-surface-form",
    ]

    private var previousPushPermission: Any?

    override func setUp() {
        super.setUp()
        executionTimeAllowance = 120
        previousPushPermission = UserDefaults.standard.object(forKey: "push-permission")
        // Keep `08-permission` from raising SpringBoard's system alert during the suite.
        UserDefaults.standard.set("granted", forKey: "push-permission")
    }

    override func tearDown() {
        if let previousPushPermission {
            UserDefaults.standard.set(previousPushPermission, forKey: "push-permission")
        } else {
            UserDefaults.standard.removeObject(forKey: "push-permission")
        }
        super.tearDown()
    }

    func testAllMockupsHaveUniqueIDs() {
        XCTAssertFalse(Mockup.all.isEmpty, "Mockup.all should list screen fixtures")
        var seen: Set<String> = []
        var duplicates: [String] = []
        for mockup in Mockup.all {
            if !seen.insert(mockup.id).inserted {
                duplicates.append(mockup.id)
            }
        }
        XCTAssertTrue(duplicates.isEmpty, "duplicate mockup IDs: \(duplicates)")
    }

    func testEveryMockupLaysOutWithoutCrashing() {
        let host = ScreenTestWindow()
        defer { host.tearDown() }

        for mockup in Mockup.all {
            let bounds = host.layout(MockupHost(mockup: mockup))
            XCTAssertEqual(
                bounds.size,
                host.size,
                "mockup \(mockup.id) did not lay out to the window size"
            )
        }
    }

    func testKeyScreensRenderNonBlankInLightMode() {
        let host = ScreenTestWindow()
        defer { host.tearDown() }

        for id in Self.keyMockupIDs {
            guard let mockup = Mockup.named(id) else {
                XCTFail("missing mockup \(id)")
                continue
            }
            let image = host.render(MockupHost(mockup: mockup))
            XCTAssertTrue(
                image.hasVisibleVariation,
                "mockup \(id) rendered a uniform/blank screen in light mode"
            )
        }
    }

    func testKeyScreensRenderNonBlankInDarkModeAndAccessibilityTextSize() {
        let host = ScreenTestWindow()
        defer { host.tearDown() }

        for id in Self.keyMockupIDs {
            guard let mockup = Mockup.named(id) else {
                XCTFail("missing mockup \(id)")
                continue
            }
            let image = host.render(
                MockupHost(mockup: mockup),
                style: .dark,
                contentSize: .accessibilityExtraLarge
            )
            XCTAssertTrue(
                image.hasVisibleVariation,
                "mockup \(id) rendered blank in dark mode at accessibility text size"
            )
        }
    }
}

@MainActor
final class ScreenTestWindow {
    private let window: UIWindow
    let size = CGSize(width: 393, height: 852)

    init() {
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first
        {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.frame = CGRect(origin: .zero, size: size)
        window.makeKeyAndVisible()
    }

    @discardableResult
    func layout<Content: View>(
        _ view: Content,
        style: UIUserInterfaceStyle = .light,
        contentSize: UIContentSizeCategory = .large
    ) -> CGRect {
        let controller = UIHostingController(rootView: view)
        controller.overrideUserInterfaceStyle = style
        controller.traitOverrides.preferredContentSizeCategory = contentSize
        window.overrideUserInterfaceStyle = style
        window.rootViewController = controller
        window.layoutIfNeeded()
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        return controller.view.bounds
    }

    func render<Content: View>(
        _ view: Content,
        style: UIUserInterfaceStyle = .light,
        contentSize: UIContentSizeCategory = .large
    ) -> UIImage {
        layout(view, style: style, contentSize: contentSize)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    func tearDown() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

extension UIImage {
    /// True when the rendered image is not a single flat color.
    var hasVisibleVariation: Bool {
        guard let cgImage,
              let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data)
        else { return false }

        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = max(cgImage.bitsPerPixel / 8, 1)
        let bytesPerRow = cgImage.bytesPerRow
        guard width > 0, height > 0, bytesPerPixel >= 3 else { return false }

        let r0 = bytes[0]
        let g0 = bytes[1]
        let b0 = bytes[2]
        let stepX = max(width / 32, 1)
        let stepY = max(height / 32, 1)
        for y in stride(from: 0, to: height, by: stepY) {
            let row = y * bytesPerRow
            for x in stride(from: 0, to: width, by: stepX) {
                let px = row + x * bytesPerPixel
                if bytes[px] != r0 || bytes[px + 1] != g0 || bytes[px + 2] != b0 {
                    return true
                }
            }
        }
        return false
    }
}
