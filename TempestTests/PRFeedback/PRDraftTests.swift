import XCTest
@testable import Tempest

final class PRDraftTests: XCTestCase {
    func testDraftCreation() {
        let metadata = CommentMetadata(
            author: "reviewer1",
            body: "Fix the nil case",
            path: "Sources/Auth/Login.swift",
            line: 42,
            commentID: 12345
        )
        let draft = PRDraft(
            workspaceName: "auth-refactor",
            repo: "owner/repo",
            prNumber: 47,
            prURL: "https://github.com/owner/repo/pull/47",
            nodeID: "PRRC_kwDOABC456",
            replyText: "Good catch",
            hasCodeChange: true,
            commitDescription: "Add nil guard",
            commitRef: "qvsvumyl",
            commentMetadata: metadata
        )
        XCTAssertEqual(draft.status, .pending)
        XCTAssertEqual(draft.nodeID, "PRRC_kwDOABC456")
        XCTAssertTrue(draft.hasCodeChange)
    }

    func testDraftStatusTransitions() {
        var draft = PRDraft(
            workspaceName: "ws",
            repo: "o/r",
            prNumber: 1,
            prURL: "url",
            nodeID: "N1",
            replyText: "reply",
            hasCodeChange: false,
            commitDescription: nil,
            commitRef: nil,
            commentMetadata: CommentMetadata(author: "a", body: "b", path: nil, line: nil, commentID: 1)
        )
        XCTAssertEqual(draft.status, .pending)
        draft.status = .approved
        XCTAssertEqual(draft.status, .approved)
        draft.status = .sent
        XCTAssertEqual(draft.status, .sent)
    }

    func testDraftReplyEditable() {
        var draft = PRDraft(
            workspaceName: "ws",
            repo: "o/r",
            prNumber: 1,
            prURL: "url",
            nodeID: "N1",
            replyText: "original",
            hasCodeChange: false,
            commitDescription: nil,
            commitRef: nil,
            commentMetadata: CommentMetadata(author: "a", body: "b", path: nil, line: nil, commentID: 1)
        )
        draft.replyText = "edited"
        XCTAssertEqual(draft.replyText, "edited")
    }

    func testDraftStatusFailed() {
        var draft = PRDraft(
            workspaceName: "ws",
            repo: "o/r",
            prNumber: 1,
            prURL: "url",
            nodeID: "N1",
            replyText: "reply",
            hasCodeChange: true,
            commitDescription: "fix",
            commitRef: "abc123",
            commentMetadata: CommentMetadata(author: "a", body: "b", path: nil, line: nil, commentID: 1)
        )
        draft.status = .failed("Push failed: merge conflict")
        if case .failed(let msg) = draft.status {
            XCTAssertTrue(msg.contains("merge conflict"))
        } else {
            XCTFail("Expected failed status")
        }
    }
}
