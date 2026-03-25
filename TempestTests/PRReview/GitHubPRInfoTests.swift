import XCTest
@testable import Tempest

final class GitHubPRInfoTests: XCTestCase {

    func testParseValidJSON() throws {
        let json = """
        {
            "title": "Fix auth token refresh",
            "headRefName": "fix-auth-token",
            "url": "https://github.com/owner/repo/pull/142"
        }
        """
        let info = try GitHubPRInfo.parse(from: json, number: 142)
        XCTAssertEqual(info.number, 142)
        XCTAssertEqual(info.title, "Fix auth token refresh")
        XCTAssertEqual(info.headRefName, "fix-auth-token")
        XCTAssertEqual(info.url, "https://github.com/owner/repo/pull/142")
    }

    func testParseInvalidJSON() {
        XCTAssertThrowsError(try GitHubPRInfo.parse(from: "not json", number: 1))
    }

    func testWorkspaceName() throws {
        let info = GitHubPRInfo(number: 142, title: "Fix auth token refresh!", headRefName: "fix-auth", url: "https://example.com")
        XCTAssertEqual(info.workspaceName, "pr-142-fix-auth-token-refresh")
    }

    func testWorkspaceNameTruncation() throws {
        let longTitle = String(repeating: "word ", count: 20)
        let info = GitHubPRInfo(number: 1, title: longTitle, headRefName: "branch", url: "https://example.com")
        XCTAssertLessThanOrEqual(info.workspaceName.count, 50)
    }

    func testWorkspaceNameSpecialChars() throws {
        let info = GitHubPRInfo(number: 99, title: "feat(api): add /users endpoint [WIP]", headRefName: "branch", url: "https://example.com")
        let name = info.workspaceName
        let allowed = CharacterSet.lowercaseLetters.union(.decimalDigits).union(CharacterSet(charactersIn: "-"))
        XCTAssertTrue(name.unicodeScalars.allSatisfy { allowed.contains($0) })
    }
}
