import XCTest
@testable import Tempest

@MainActor
final class PRCommentQueueTests: XCTestCase {
    func testSendsFirstCommentImmediately() {
        let queue = PRCommentQueue()
        var sentEvents: [(String, String)] = []
        queue.sendEvent = { workspace, event, data in
            sentEvents.append((workspace, data))
        }

        let comments = [
            GitHubReviewComment(id: 1, nodeID: "N1", user: .init(login: "rev"), body: "fix", path: "f.swift", line: 1, diffHunk: nil),
            GitHubReviewComment(id: 2, nodeID: "N2", user: .init(login: "rev"), body: "also fix", path: "g.swift", line: 2, diffHunk: nil),
        ]

        queue.enqueue(comments: comments, workspace: "ws")

        // Only the first comment should be sent
        XCTAssertEqual(sentEvents.count, 1)
        XCTAssertTrue(sentEvents[0].1.contains("N1"))
        XCTAssertTrue(queue.isProcessing(workspace: "ws"))
        XCTAssertEqual(queue.pendingCount(workspace: "ws"), 1)
    }

    func testSendsNextAfterDraftReceived() {
        let queue = PRCommentQueue()
        var sentEvents: [(String, String)] = []
        queue.sendEvent = { workspace, _, data in
            sentEvents.append((workspace, data))
        }

        let comments = [
            GitHubReviewComment(id: 1, nodeID: "N1", user: .init(login: "rev"), body: "fix", path: "f.swift", line: 1, diffHunk: nil),
            GitHubReviewComment(id: 2, nodeID: "N2", user: .init(login: "rev"), body: "also fix", path: "g.swift", line: 2, diffHunk: nil),
            GitHubReviewComment(id: 3, nodeID: "N3", user: .init(login: "rev"), body: "one more", path: "h.swift", line: 3, diffHunk: nil),
        ]

        queue.enqueue(comments: comments, workspace: "ws")
        XCTAssertEqual(sentEvents.count, 1)

        // Simulate draft received for first comment
        queue.draftReceived(workspace: "ws", nodeID: "N1")
        XCTAssertEqual(sentEvents.count, 2)
        XCTAssertTrue(sentEvents[1].1.contains("N2"))

        // Simulate draft received for second comment
        queue.draftReceived(workspace: "ws", nodeID: "N2")
        XCTAssertEqual(sentEvents.count, 3)
        XCTAssertTrue(sentEvents[2].1.contains("N3"))

        // After last draft, queue is empty
        queue.draftReceived(workspace: "ws", nodeID: "N3")
        XCTAssertFalse(queue.isProcessing(workspace: "ws"))
        XCTAssertEqual(queue.pendingCount(workspace: "ws"), 0)
    }

    func testIndependentWorkspaceQueues() {
        let queue = PRCommentQueue()
        var sentEvents: [(String, String)] = []
        queue.sendEvent = { workspace, _, data in
            sentEvents.append((workspace, data))
        }

        let c1 = [GitHubReviewComment(id: 1, nodeID: "N1", user: .init(login: "rev"), body: "a", path: nil, line: nil, diffHunk: nil)]
        let c2 = [GitHubReviewComment(id: 2, nodeID: "N2", user: .init(login: "rev"), body: "b", path: nil, line: nil, diffHunk: nil)]

        queue.enqueue(comments: c1, workspace: "ws1")
        queue.enqueue(comments: c2, workspace: "ws2")

        // Both workspaces should send immediately (independent queues)
        XCTAssertEqual(sentEvents.count, 2)
        XCTAssertEqual(sentEvents[0].0, "ws1")
        XCTAssertEqual(sentEvents[1].0, "ws2")
    }

    func testClearRemovesQueueAndInFlight() {
        let queue = PRCommentQueue()
        queue.sendEvent = { _, _, _ in }

        let comments = [
            GitHubReviewComment(id: 1, nodeID: "N1", user: .init(login: "rev"), body: "a", path: nil, line: nil, diffHunk: nil),
            GitHubReviewComment(id: 2, nodeID: "N2", user: .init(login: "rev"), body: "b", path: nil, line: nil, diffHunk: nil),
        ]
        queue.enqueue(comments: comments, workspace: "ws")
        XCTAssertTrue(queue.isProcessing(workspace: "ws"))

        queue.clear(workspace: "ws")
        XCTAssertFalse(queue.isProcessing(workspace: "ws"))
        XCTAssertEqual(queue.pendingCount(workspace: "ws"), 0)
    }
}
