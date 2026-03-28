import XCTest
@testable import Tempest

final class PRPollerTests: XCTestCase {
    func testParseGitHubComment() throws {
        let json = """
        {
            "id": 12345,
            "node_id": "PRRC_kwDOABC456",
            "user": {"login": "reviewer1"},
            "body": "Fix the nil case",
            "path": "Sources/Auth/Login.swift",
            "line": 42,
            "diff_hunk": "@@ -40,6 +40,8 @@"
        }
        """
        let data = Data(json.utf8)
        let comment = try JSONDecoder().decode(GitHubReviewComment.self, from: data)
        XCTAssertEqual(comment.nodeID, "PRRC_kwDOABC456")
        XCTAssertEqual(comment.id, 12345)
        XCTAssertEqual(comment.user.login, "reviewer1")
        XCTAssertEqual(comment.path, "Sources/Auth/Login.swift")
    }

    func testFilterSeenComments() {
        let comments = [
            GitHubReviewComment(id: 1, nodeID: "N1", user: .init(login: "a"), body: "b", path: "p", line: 1, diffHunk: "d"),
            GitHubReviewComment(id: 2, nodeID: "N2", user: .init(login: "a"), body: "b", path: "p", line: 2, diffHunk: "d"),
            GitHubReviewComment(id: 3, nodeID: "N3", user: .init(login: "a"), body: "b", path: "p", line: 3, diffHunk: "d"),
        ]
        let seen: Set<String> = ["N1", "N3"]
        let filtered = PRPoller.filterNew(comments: comments, seen: seen, prOwner: "other")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0].nodeID, "N2")
    }

    func testFilterOutPROwner() {
        let comments = [
            GitHubReviewComment(id: 1, nodeID: "N1", user: .init(login: "me"), body: "b", path: "p", line: 1, diffHunk: "d"),
            GitHubReviewComment(id: 2, nodeID: "N2", user: .init(login: "reviewer"), body: "b", path: "p", line: 2, diffHunk: "d"),
        ]
        let filtered = PRPoller.filterNew(comments: comments, seen: [], prOwner: "me")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0].user.login, "reviewer")
    }

    func testFilterOutResolvedComments() {
        let comments = [
            GitHubReviewComment(id: 1, nodeID: "N1", user: .init(login: "rev"), body: "b", path: "p", line: 1, diffHunk: "d"),
            GitHubReviewComment(id: 2, nodeID: "N2", user: .init(login: "rev"), body: "b", path: "p", line: 2, diffHunk: "d"),
            GitHubReviewComment(id: 3, nodeID: "N3", user: .init(login: "rev"), body: "b", path: "p", line: 3, diffHunk: "d"),
        ]
        let resolved: Set<String> = ["N2"]
        let filtered = PRPoller.filterNew(comments: comments, seen: [], prOwner: "other", resolvedNodeIDs: resolved)
        XCTAssertEqual(filtered.count, 2)
        XCTAssertEqual(filtered.map(\.nodeID), ["N1", "N3"])
    }

    func testConvertToStoredComment() {
        let ghComment = GitHubReviewComment(id: 99, nodeID: "N99", user: .init(login: "rev"), body: "fix", path: "f.swift", line: 5, diffHunk: "@@")
        let stored = ghComment.toStoredComment()
        XCTAssertEqual(stored.nodeID, "N99")
        XCTAssertEqual(stored.commentID, 99)
        XCTAssertEqual(stored.author, "rev")
    }
}
