#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import RhoMobileCore
import UniformTypeIdentifiers

/// The images the mockups show, drawn here as PNGs, and what a fetch of
/// each gives, as the client would: a file the reply names, a prompt's
/// attached screenshot, the image a `read_file` returned, and a file
/// that isn't there.
extension Fixtures {
    /// A chart of the redial's latency by build: a reply's image by path.
    static let plot = png(width: 1280, height: 640) { context, size in
        fill(context, CGRect(origin: .zero, size: size), 0xF7F8FA)
        // Grid lines, then the line, with its spike.
        for row in 1 ... 4 {
            fill(context, CGRect(x: 80, y: CGFloat(row) * 120, width: size.width - 120, height: 2), 0xDDE1E8)
        }
        let points: [CGFloat] = [420, 430, 410, 425, 415, 140, 400, 420, 430, 425, 415, 420]
        context.setStrokeColor(color(0x4A6FD0))
        context.setLineWidth(8)
        context.setLineJoin(.round)
        context.addLines(between: points.enumerated().map { n, y in
            CGPoint(x: 80 + CGFloat(n) * (size.width - 160) / CGFloat(points.count - 1), y: y)
        })
        context.strokePath()
        fill(context, CGRect(x: 76, y: 40, width: 4, height: size.height - 80), 0x8A93A6)
        fill(context, CGRect(x: 76, y: size.height - 44, width: size.width - 116, height: 4), 0x8A93A6)
    }

    /// The screenshot a prompt attached: a window with an error banner.
    static let screenshot = png(width: 1170, height: 760) { context, size in
        fill(context, CGRect(origin: .zero, size: size), 0x1E2128)
        fill(context, CGRect(x: 0, y: 0, width: size.width, height: 70), 0x2B2F38)
        for (n, hex) in [0xEC6B5E, 0xDDA552, 0x5CB88A].enumerated() {
            context.setFillColor(color(UInt32(hex)))
            context.fillEllipse(in: CGRect(x: 30 + CGFloat(n) * 44, y: 22, width: 26, height: 26))
        }
        fill(context, CGRect(x: 60, y: 130, width: size.width - 120, height: 90), 0x5A2420)
        fill(context, CGRect(x: 90, y: 160, width: 520, height: 30), 0xEC6B5E)
        for line in 0 ..< 8 {
            let width = [880, 720, 960, 640, 820, 540, 900, 700][line]
            fill(context, CGRect(x: 60, y: 270 + CGFloat(line) * 56, width: CGFloat(width), height: 24), 0x4A505C)
        }
    }

    /// The image `read_file` returned of the app's icon.
    static let icon = png(width: 512, height: 512) { context, size in
        fill(context, CGRect(origin: .zero, size: size), 0x4A6FD0)
        context.setFillColor(color(0xFFFFFF))
        context.fillEllipse(in: CGRect(x: 136, y: 136, width: 240, height: 240))
        fill(context, CGRect(x: 236, y: 60, width: 40, height: 140), 0xFFFFFF)
    }

    /// The bytes of the image `key` names, as `Client.image` would give
    /// them.
    @Sendable static func picture(_ key: PictureKey) throws -> Data {
        switch key.image {
        case let .file(_, src):
            switch src {
            case "plot.png", "latency.png": return plot
            case let src where src.hasPrefix("https:"):
                throw ImageError.Refused(message: "Rho shows images from files, not https: links.")
            default: throw ImageError.Unread(message: "There's no file there.")
            }
        case let .held(_, _, bytes, _):
            guard let held = [screenshot, icon].first(where: { UInt64($0.count) == bytes }) else {
                throw ImageError.Unread(message: "It's no longer in the session.")
            }
            return held
        case .surface: return plot
        }
    }

    /// `image` as an entry holds it, numbered by `timeline`.
    static func held(_ image: Data, index: UInt32 = 0) -> ImageRef {
        .held(entry: 0, index: index, bytes: UInt64(image.count), hash: 0)
    }

    private static func png(width: Int, height: Int, draw: (CGContext, CGSize) -> Void) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Top-down, as the drawings are written.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(context, CGSize(width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private static func fill(_ context: CGContext, _ rect: CGRect, _ hex: UInt32) {
        context.setFillColor(color(hex))
        context.fill(rect)
    }

    private static func color(_ hex: UInt32) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1
        )
    }
}
#endif

#if DEBUG
/// The sessions the image and Markdown mockups show.
extension Fixtures {
    static let pictured = SessionKey(machine: workstation, id: "s-plot")
    static let notes = SessionKey(machine: workstation, id: "s-notes")
    static let diagram = SessionKey(machine: workstation, id: "s-diagram")
    static let markdownLong = SessionKey(machine: workstation, id: "s-markdown-long")
    static let markdownPicture = SessionKey(machine: workstation, id: "s-markdown-picture")

    /// The prompt's screenshot, the icon `read_file` returned, and the
    /// reply's chart by path, with a file it names that isn't there.
    static let picturedDone = timeline(
        [
            user("The redial got slow on some builds. This is what I see:", images: [held(screenshot)]),
            work("Read 1 file", lead: .tool(.read), [
                tool("read_file(assets/icon.png)", .read, facts: [.stat("512×512 PNG")], images: [held(icon)]),
            ]),
            agent("""
            The redial's latency by build:

            ![Latency by build](plot.png)

            Build 412 is the spike: it waited the whole 5 s before declaring a stall. The flame graph isn't written yet:

            ![Flame graph of the redial](flame.png)
            """),
        ],
        state: .idle,
        took: [14]
    )

    /// A reply with what Markdown draws: a heading, a list, a table, code,
    /// math and a quote.
    static let notesDone = timeline(
        [
            user("Sum up the stall fix."),
            agent(#"""
            ## What changed

            The heartbeat waits on the **`Stalled`** event, not a fixed clock:

            1. Probe after 2 s of quiet.
            2. Declare a stall 5 s later.
            3. Redial at once.

            | Build | p50 | p99 |
            |------:|----:|----:|
            | 410 | 0.8 s | 1.9 s |
            | 412 | 5.1 s | 5.4 s |
            | 413 | 0.7 s | 1.6 s |

            ```rust
            fn stalled(&self, quiet: Duration) -> bool {
                quiet >= PROBE + STALL
            }
            ```

            The wait is $t = t_{probe} + t_{stall}$, so a slow runner can't end it early.

            > CI ran it 50 times without a failure.
            """#),
        ],
        state: .idle,
        took: [6]
    )

    /// A reply with an image and a diagram, which shows as its code.
    static let diagramDone = timeline(
        [
            user("Draw the redial."),
            agent("""
            ![Latency by build](plot.png)

            ```mermaid
            graph TD
              Quiet --> Probe --> Stall --> Redial
            ```
            """),
        ],
        state: .idle,
        took: [4]
    )

    /// The rows the image and Markdown mockups open.
    static let mediaRows = [
        row(pictured, ["rho-ui"], "Find why the redial got slow", .idle, ago: 1),
        row(notes, ["rho-ui"], "Sum up the stall fix", .idle, ago: 2),
        row(diagram, ["rho-ui"], "Draw the redial", .idle, ago: 3),
        row(markdownLong, ["rho-ui"], "Show the long Markdown", .idle, ago: 4),
        row(markdownPicture, ["rho-ui"], "Show the tall picture", .idle, ago: 5),
    ]

    /// A reply long enough to render lazily, with a reference link, a
    /// loose list continuation, indented code and an HTML block.
    static let markdownLongDone = timeline(
        [
            user("Show the long Markdown."),
            agent(markdownLongText),
        ],
        state: .idle,
        took: [5]
    )

    static let markdownLongText = """
        See [the docs][docs] for more.

        Paragraph 2

        - first item

          continuation of first

        - second item

        Paragraph 5

            let x = 1

            let y = 2

        <div>
        hello

        world
        </div>

        Paragraph 8

        Paragraph 9

        [docs]: https://example.com
        """

    /// A tall reply whose picture sits at the top, so a bottom visibility
    /// probe can miss it while the picture is on screen.
    static let markdownPictureDone = timeline(
        [
            user("Show the tall picture."),
            agent(
                """
                ![Latency by build](plot.png)

                """ + (1 ... 16).map { "Paragraph \($0). The redial waited on the stall before it retried." }.joined(separator: "\n\n")
            ),
        ],
        state: .idle,
        took: [4]
    )

    /// A finished notes session holding one table fixture.
    static func tableDone(_ table: String) -> LoadedTimeline {
        timeline(
            [
                user("Show the results as a table."),
                agent("Here is the table.\n\n\(table)"),
            ],
            state: .idle,
            took: [3]
        )
    }

    /// Two short text columns and one narrow numeric column.
    static let narrowTable = #"""
    | Build | Result | p99 |
    |---|---|---:|
    | 410 | passed | 1.9 s |
    | 412 | failed | 5.4 s |
    | 413 | passed | 1.6 s |
    """#

    /// Seven columns with long prose cells, wide enough to overflow sideways.
    static let wideTable = #"""
    | Build | Commit | Result | First failure | Duration | Owner | Notes |
    |---:|:---:|---|---|---:|---|---|
    | 410 | `a91f2c0` | passed | none in fifty consecutive runs | 1.9 s | release | ordinary steady-state case |
    | 412 | `e77b19d` | failed | heartbeat waits past the deadline before redial | 5.4 s | runtime | redial starts too late |
    | 413 | `81c44aa` | passed | none after the stalled-event fix | 1.6 s | runtime | regression coverage added |
    | 414 | `f0d3e21` | flaky | network teardown outlives the test harness | 3.8 s | bridge | intermittent but repeatable |
    """#

    /// Eighteen rows, enough to show how repeated rows read at both text sizes.
    static let longTable = (["| Run | State | Duration |", "|---:|---|---:|"] + (1 ... 18).map {
        "| \($0) | \($0.isMultiple(of: 6) ? "failed" : "passed") | \(String(format: "%.1f", 1.2 + Double($0) / 10)) s |"
    }).joined(separator: "\n")

    /// Inline code, links, alignment and tabular numbers in one small table.
    static let mixedTable = #"""
    | Check | Result | Value |
    |---|---|---:|
    | `cargo test` | [Linux](https://github.com/matthewyjiang/rho-mobile/actions) | 184 |
    | `xctest` | [iOS 27](https://github.com/matthewyjiang/rho-mobile/actions) | 96 |
    | `gate` | **passed** | 2,048 |
    | [PR #32](https://github.com/matthewyjiang/rho-mobile/pull/32) | merged | 32 |
    """#
}
#endif
