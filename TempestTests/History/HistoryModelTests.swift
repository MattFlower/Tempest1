import XCTest
@testable import Tempest

final class HistoryModelTests: XCTestCase {

    func testSearchScopeProject() {
        let scope = SearchScope.project(path: "-Users-test-repo")
        if case .project(let path) = scope {
            XCTAssertEqual(path, "-Users-test-repo")
        } else {
            XCTFail("Expected .project scope")
        }
    }

    func testSessionSummaryInit() {
        let s = SessionSummary(
            id: "abc-123", projectPath: "-Users-test",
            firstPrompt: "Fix the auth bug",
            createdAt: "2026-03-22T10:00:00Z",
            modifiedAt: "2026-03-22T11:00:00Z",
            gitBranch: "feature/auth"
        )
        XCTAssertEqual(s.displayTitle, "Fix the auth bug")
    }

    func testSessionSummaryFallsBackToUntitled() {
        let s = SessionSummary(
            id: "abc", projectPath: "-Users-test",
            firstPrompt: nil, createdAt: nil, modifiedAt: nil, gitBranch: nil
        )
        XCTAssertEqual(s.displayTitle, "Untitled Session")
    }

    func testSessionSummaryStripsTags() {
        let s = SessionSummary(
            id: "abc", projectPath: "-Users-test",
            firstPrompt: "<command-name>foo</command-name> bar",
            createdAt: nil, modifiedAt: nil, gitBranch: nil
        )
        XCTAssertEqual(s.displayTitle, "foo bar")
    }

    func testToolCallInfoInit() {
        let tc = ToolCallInfo(name: "Bash", inputSummary: "ls -la")
        XCTAssertEqual(tc.name, "Bash")
        XCTAssertEqual(tc.inputParamCount, 1)
    }
}
