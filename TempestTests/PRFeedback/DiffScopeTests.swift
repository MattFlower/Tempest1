import XCTest
@testable import Tempest

final class DiffScopeTests: XCTestCase {
    func testSingleCommitLabel() {
        let scope = DiffScope.singleCommit(ref: "qvsvumyl")
        XCTAssertEqual(scope.label, "Commit: qvsvu…")
    }

    func testSingleCommitEquality() {
        let a = DiffScope.singleCommit(ref: "abc123")
        let b = DiffScope.singleCommit(ref: "abc123")
        let c = DiffScope.singleCommit(ref: "def456")
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    func testSingleCommitNotEqualToOtherScopes() {
        let single = DiffScope.singleCommit(ref: "abc")
        XCTAssertNotEqual(single, .currentChange)
        XCTAssertNotEqual(single, .sinceTrunk)
    }
}
