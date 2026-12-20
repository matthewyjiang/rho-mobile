import XCTest

/// Push failures are independent: a network success must not erase a
/// durable-write failure, or an off choice could look safely off here and
/// still come back on after restart.
final class PushProblemTests: XCTestCase {
    func testNetworkSuccessDoesNotClearAPersistenceFailure() {
        var problems = PushProblemSet()
        problems.set(.persistence, problem: "the machines file couldn't be written")
        problems.set(.network, problem: "the daemon refused")
        XCTAssertEqual(problems.text, "the machines file couldn't be written")

        problems.set(.network, problem: nil)
        XCTAssertEqual(problems.text, "the machines file couldn't be written")
        problems.set(.persistence, problem: nil)
        XCTAssertNil(problems.text)
    }
}
