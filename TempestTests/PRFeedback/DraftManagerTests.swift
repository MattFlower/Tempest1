import XCTest
@testable import Tempest

@MainActor
final class DraftManagerTests: XCTestCase {
    func testAddDraft() {
        let manager = DraftManager()
        let comment = StoredComment(
            nodeID: "N1", commentID: 123, author: "rev",
            body: "fix this", path: "File.swift", line: 10, diffHunk: nil
        )
        let monitor = PRMonitorState(
            workspaceName: "ws", repo: "o/r", prNumber: 1, prURL: "url",
            prOwner: "me", seenCommentIDs: ["N1"], lastPoll: Date(), isActive: true,
            storedComments: ["N1": comment]
        )
        let body = DraftPostBody(
            nodeID: "N1", replyText: "Fixed", hasCodeChange: true,
            commitDescription: "Fix it", commitRef: "abc"
        )
        manager.addDraft(from: body, workspace: "ws", monitor: monitor)
        XCTAssertEqual(manager.drafts.count, 1)
        XCTAssertEqual(manager.drafts[0].commentMetadata.commentID, 123)
        XCTAssertEqual(manager.drafts[0].status, .pending)
    }

    func testDraftsForWorkspace() {
        let manager = DraftManager()
        let comment1 = StoredComment(
            nodeID: "N1", commentID: 1, author: "a", body: "b",
            path: nil, line: nil, diffHunk: nil
        )
        let comment2 = StoredComment(
            nodeID: "N2", commentID: 2, author: "a", body: "c",
            path: nil, line: nil, diffHunk: nil
        )
        let monitor = PRMonitorState(
            workspaceName: "ws1", repo: "o/r", prNumber: 1, prURL: "url",
            prOwner: "me", seenCommentIDs: ["N1", "N2"], lastPoll: Date(), isActive: true,
            storedComments: ["N1": comment1, "N2": comment2]
        )
        let body1 = DraftPostBody(
            nodeID: "N1", replyText: "reply", hasCodeChange: false,
            commitDescription: nil, commitRef: nil
        )
        let body2 = DraftPostBody(
            nodeID: "N2", replyText: "reply2", hasCodeChange: false,
            commitDescription: nil, commitRef: nil
        )
        manager.addDraft(from: body1, workspace: "ws1", monitor: monitor)
        manager.addDraft(from: body2, workspace: "ws1", monitor: monitor)

        XCTAssertEqual(manager.drafts(for: "ws1").count, 2)
        XCTAssertEqual(manager.drafts(for: "ws2").count, 0)
    }

    func testPendingDrafts() {
        let manager = DraftManager()
        let comment1 = StoredComment(
            nodeID: "N1", commentID: 1, author: "a", body: "b",
            path: nil, line: nil, diffHunk: nil
        )
        let comment2 = StoredComment(
            nodeID: "N2", commentID: 2, author: "a", body: "c",
            path: nil, line: nil, diffHunk: nil
        )
        let monitor = PRMonitorState(
            workspaceName: "ws", repo: "o/r", prNumber: 1, prURL: "url",
            prOwner: "me", seenCommentIDs: ["N1", "N2"], lastPoll: Date(), isActive: true,
            storedComments: ["N1": comment1, "N2": comment2]
        )
        let body1 = DraftPostBody(
            nodeID: "N1", replyText: "reply", hasCodeChange: false,
            commitDescription: nil, commitRef: nil
        )
        let body2 = DraftPostBody(
            nodeID: "N2", replyText: "reply2", hasCodeChange: false,
            commitDescription: nil, commitRef: nil
        )
        manager.addDraft(from: body1, workspace: "ws", monitor: monitor)
        manager.addDraft(from: body2, workspace: "ws", monitor: monitor)
        XCTAssertEqual(manager.pendingDrafts(for: "ws").count, 2)

        manager.drafts[0].status = .sent
        XCTAssertEqual(manager.pendingDrafts(for: "ws").count, 1)
    }

    func testDuplicateNodeIDSkipped() {
        let manager = DraftManager()
        let comment = StoredComment(
            nodeID: "N1", commentID: 1, author: "a", body: "b",
            path: nil, line: nil, diffHunk: nil
        )
        let monitor = PRMonitorState(
            workspaceName: "ws", repo: "o/r", prNumber: 1, prURL: "url",
            prOwner: "me", seenCommentIDs: ["N1"], lastPoll: Date(), isActive: true,
            storedComments: ["N1": comment]
        )
        let body = DraftPostBody(
            nodeID: "N1", replyText: "reply", hasCodeChange: false,
            commitDescription: nil, commitRef: nil
        )
        manager.addDraft(from: body, workspace: "ws", monitor: monitor)
        manager.addDraft(from: body, workspace: "ws", monitor: monitor)

        // Second add with same node_id should be skipped
        XCTAssertEqual(manager.drafts.count, 1)
    }

    func testSameNodeIDDifferentWorkspacesAllowed() {
        let manager = DraftManager()
        let comment = StoredComment(
            nodeID: "N1", commentID: 1, author: "a", body: "b",
            path: nil, line: nil, diffHunk: nil
        )
        let monitor1 = PRMonitorState(
            workspaceName: "ws1", repo: "o/r", prNumber: 1, prURL: "url",
            prOwner: "me", seenCommentIDs: ["N1"], lastPoll: Date(), isActive: true,
            storedComments: ["N1": comment]
        )
        let monitor2 = PRMonitorState(
            workspaceName: "ws2", repo: "o/r", prNumber: 1, prURL: "url",
            prOwner: "me", seenCommentIDs: ["N1"], lastPoll: Date(), isActive: true,
            storedComments: ["N1": comment]
        )
        let body = DraftPostBody(
            nodeID: "N1", replyText: "reply", hasCodeChange: false,
            commitDescription: nil, commitRef: nil
        )
        manager.addDraft(from: body, workspace: "ws1", monitor: monitor1)
        manager.addDraft(from: body, workspace: "ws2", monitor: monitor2)

        // Same node_id in different workspaces should both be added
        XCTAssertEqual(manager.drafts.count, 2)
    }
}
