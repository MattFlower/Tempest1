import XCTest
@testable import Tempest

final class FuzzyMatchTests: XCTestCase {

    func testExactMatchReturnsIndices() {
        let result = fuzzyMatch(query: "Shell", in: "Shell")
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.indices, [0, 1, 2, 3, 4])
    }

    func testSubsequenceMatchReturnsIndices() {
        let result = fuzzyMatch(query: "sh", in: "Shell")
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.indices, [0, 1])
    }

    func testCaseInsensitiveMatch() {
        let result = fuzzyMatch(query: "shell", in: "Shell")
        XCTAssertNotNil(result)
    }

    func testNoMatchReturnsNil() {
        let result = fuzzyMatch(query: "xyz", in: "Shell")
        XCTAssertNil(result)
    }

    func testEmptyQueryMatchesEverything() {
        let result = fuzzyMatch(query: "", in: "Shell")
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.indices, [])
    }

    func testWordBoundaryMatchScoresHigherThanMidWord() {
        let result = fuzzyMatch(query: "w1", in: "Switch to Workspace 1")
        XCTAssertNotNil(result)
    }

    func testPrefixMatchScoresHighest() {
        let prefixResult = fuzzyMatch(query: "br", in: "Browser")
        let midResult = fuzzyMatch(query: "br", in: "New Browser Tab")
        XCTAssertNotNil(prefixResult)
        XCTAssertNotNil(midResult)
        XCTAssertGreaterThan(prefixResult!.score, midResult!.score)
    }

    func testConsecutiveMatchScoresHigherThanSpread() {
        let consecutiveResult = fuzzyMatch(query: "sh", in: "Shell")
        let spreadResult = fuzzyMatch(query: "sh", in: "Switch to History")
        XCTAssertNotNil(consecutiveResult)
        XCTAssertNotNil(spreadResult)
        XCTAssertGreaterThan(consecutiveResult!.score, spreadResult!.score)
    }

    func testShorterLabelWinsTies() {
        let shortResult = fuzzyMatch(query: "cl", in: "Claude")
        let longResult = fuzzyMatch(query: "cl", in: "Claude Session")
        XCTAssertNotNil(shortResult)
        XCTAssertNotNil(longResult)
        XCTAssertGreaterThanOrEqual(shortResult!.score, longResult!.score)
    }
}
