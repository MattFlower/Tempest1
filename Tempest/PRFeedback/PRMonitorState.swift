import Foundation

struct PRMonitorState: Sendable {
    let workspaceName: String
    let repo: String      // "owner/repo" format
    let prNumber: Int
    let prURL: String
    let prOwner: String   // GitHub login of the PR author (for filtering)
    var seenCommentIDs: Set<String>
    var lastPoll: Date
    var isActive: Bool
    var storedComments: [String: StoredComment]  // keyed by node_id
}

/// Full comment record stored in PRMonitorState for draft enrichment.
/// commentID maps to GitHub's REST API integer ID; nodeID maps to the GraphQL node ID.
struct StoredComment: Sendable {
    let nodeID: String
    let commentID: Int
    let author: String
    let body: String
    let path: String?
    let line: Int?
    let diffHunk: String?
}
