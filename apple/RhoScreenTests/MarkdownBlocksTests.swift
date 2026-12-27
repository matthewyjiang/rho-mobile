import XCTest
@testable import rho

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
            MarkdownBlocks.blocks(in: text),
            [
                "Intro",
                """
                ```swift
                let values = (1...100).map { $0 * 2 }
                ```
                """,
                """
                | widget | before |
                |---|---|
                | Selection | 125 ms |
                """,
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
            MarkdownBlocks.blocks(in: text),
            [
                """
                - equal counts come out alphabetically
                - the test covers the tie
                """,
                "After",
            ]
        )
    }

    func testKeepsALooseOrderedListTogether() {
        let text = """
        1. first
        2. second

        3. third

        After
        """
        XCTAssertEqual(
            MarkdownBlocks.blocks(in: text),
            [
                """
                1. first
                2. second

                3. third
                """,
                "After",
            ]
        )
    }

    func testKeepsDisplayMathTogether() {
        let text = """
        Before

        $$
        x = 1
        $$

        After
        """
        XCTAssertEqual(
            MarkdownBlocks.blocks(in: text),
            [
                "Before",
                """
                $$
                x = 1
                $$
                """,
                "After",
            ]
        )
    }
}
