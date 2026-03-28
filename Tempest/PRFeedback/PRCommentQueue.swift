import Foundation

/// Queues review comments per workspace and releases them one at a time.
/// The next comment is only sent after the previous one receives a draft response.
@MainActor
final class PRCommentQueue {
    private var queues: [String: [GitHubReviewComment]] = [:]  // keyed by workspace name
    private var awaitingDraft: [String: String] = [:]  // workspace -> node_id currently being processed

    /// Called by the socket server to send an SSE event
    var sendEvent: ((_ workspace: String, _ event: String, _ data: String) -> Void)?

    /// Enqueue comments for a workspace. If nothing is in-flight, sends the first one immediately.
    func enqueue(comments: [GitHubReviewComment], workspace: String) {
        var queue = queues[workspace] ?? []
        queue.append(contentsOf: comments)
        queues[workspace] = queue

        // If nothing is currently being processed, send the next one
        if awaitingDraft[workspace] == nil {
            sendNext(workspace: workspace)
        }
    }

    /// Called when a draft is received for a workspace. Releases the next queued comment.
    func draftReceived(workspace: String, nodeID: String) {
        // Clear the in-flight marker
        if awaitingDraft[workspace] == nodeID {
            awaitingDraft.removeValue(forKey: workspace)
        }

        // Send the next queued comment
        sendNext(workspace: workspace)
    }

    /// Number of comments waiting in the queue for a workspace (not including the in-flight one).
    func pendingCount(workspace: String) -> Int {
        queues[workspace]?.count ?? 0
    }

    /// Whether a comment is currently being processed for a workspace.
    func isProcessing(workspace: String) -> Bool {
        awaitingDraft[workspace] != nil
    }

    func clear(workspace: String) {
        queues.removeValue(forKey: workspace)
        awaitingDraft.removeValue(forKey: workspace)
    }

    // MARK: - Private

    private func sendNext(workspace: String) {
        guard var queue = queues[workspace], !queue.isEmpty else { return }

        let comment = queue.removeFirst()
        queues[workspace] = queue.isEmpty ? nil : queue
        awaitingDraft[workspace] = comment.nodeID

        let encoder = JSONEncoder()
        if let data = try? encoder.encode(comment), let json = String(data: data, encoding: .utf8) {
            sendEvent?(workspace, "review_comment", json)
        }
    }
}
