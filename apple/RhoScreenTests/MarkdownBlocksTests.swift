import XCTest
@testable import rho

@MainActor
final class MarkdownBlocksTests: XCTestCase {
    func testKeepsAFenceAndATableTogether() {
        let text = """
        Intro

        ```swift
        let values = (1...100).map { $0 * 2 }
        ```

        | widget | before |
        |---|---|
        | Selection | 125 ms |

        Outro
        """
        XCTAssertEqual(
            characters(in: text),
            [
                "Intro",
                "let values = (1...100).map { $0 * 2 }\n",
                "widgetbeforeSelection125 ms",
                "Outro",
            ]
        )
    }

    func testKeepsAListTogether() {
        let text = """
        - equal counts come out alphabetically
        - the test covers the tie

        After
        """
        XCTAssertEqual(
            characters(in: text),
            [
                "equal counts come out alphabeticallythe test covers the tie",
                "After",
            ]
        )
    }

    func testResolvesAReferenceLinkInALongMessage() throws {
        let text = longMessage(
            lead: "See [the docs][docs] for more.",
            tail: "[docs]: https://example.com"
        )
        XCTAssertGreaterThan(MarkdownBlocks.blocks(in: text).count, MarkdownBlocks.lazyAfter)
        let parsed = try MessageParser().attributedString(for: text)
        XCTAssertEqual(links(in: parsed), ["https://example.com"])
        XCTAssertEqual(links(in: MarkdownBlocks.blocks(in: text)[0].content), ["https://example.com"])
        XCTAssertFalse(String(MarkdownBlocks.blocks(in: text)[0].content.characters).contains("[docs]"))
    }

    func testKeepsAFootnoteDefinitionWithTheWholeMessage() {
        let text = longMessage(lead: "Hello[^1]", tail: "[^1]: A note.")
        XCTAssertEqual(characters(in: text), unsplitCharacters(in: text))
    }

    func testKeepsALooseListContinuationWithItsItem() {
        let text = """
        - first item

          continuation of first

        - second item

        After
        """
        XCTAssertEqual(
            characters(in: text),
            [
                "first itemcontinuation of firstsecond item",
                "After",
            ]
        )
        XCTAssertEqual(characters(in: text), unsplitCharacters(in: text))
    }

    func testKeepsAnIndentedCodeBlockTogether() {
        let text = """
        Intro

            let x = 1

            let y = 2

        Outro
        """
        XCTAssertEqual(
            characters(in: text),
            [
                "Intro",
                "let x = 1\n\nlet y = 2\n",
                "Outro",
            ]
        )
    }

    func testSplitsHTMLBlocksAsTheParserDoes() {
        let text = """
        Intro

        <div>
        hello

        world
        </div>

        Outro
        """
        XCTAssertEqual(characters(in: text), unsplitCharacters(in: text))
    }

    func testKeepsDisplayMathTogether() {
        let text = """
        Before

        $$
        x = 1
        $$

        After
        """
        let blocks = MarkdownBlocks.blocks(in: text)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(String(blocks[0].content.characters), "Before")
        XCTAssertEqual(String(blocks[2].content.characters), "After")
    }

    private func characters(in text: String) -> [String] {
        MarkdownBlocks.blocks(in: text).map { String($0.content.characters) }
    }

    /// The same top-level runs one `StructuredText` would lay out.
    private func unsplitCharacters(in text: String) -> [String] {
        let parsed = (try? MessageParser().attributedString(for: text)) ?? AttributedString()
        var blocks: [String] = []
        var current: PresentationIntent.IntentType?
        var start = parsed.startIndex
        var started = false
        for run in parsed.runs {
            let intent = run.presentationIntent?.components.last
            if !started {
                current = intent
                start = run.range.lowerBound
                started = true
                continue
            }
            if intent != current {
                blocks.append(String(parsed[start ..< run.range.lowerBound].characters))
                current = intent
                start = run.range.lowerBound
            }
        }
        if started {
            blocks.append(String(parsed[start ..< parsed.endIndex].characters))
        }
        return blocks
    }

    private func links(in text: AttributedString) -> [String] {
        text.runs.compactMap(\.link?.absoluteString)
    }

    private func longMessage(lead: String, tail: String) -> String {
        ([lead] + (2 ... 9).map { "Paragraph \($0)" } + [tail]).joined(separator: "\n\n")
    }
}
