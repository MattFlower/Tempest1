import Foundation

struct PRDraft: Identifiable, Sendable {
    let id: UUID
    let workspaceName: String
    let repo: String
    let prNumber: Int
    let prURL: String
    let nodeID: String
    var replyText: String
    let hasCodeChange: Bool
    let commitDescription: String?
    let commitRef: String?
    let commentMetadata: CommentMetadata
    var status: DraftStatus
    let createdAt: Date

    init(
        workspaceName: String,
        repo: String,
        prNumber: Int,
        prURL: String,
        nodeID: String,
        replyText: String,
        hasCodeChange: Bool,
        commitDescription: String?,
        commitRef: String?,
        commentMetadata: CommentMetadata
    ) {
        self.id = UUID()
        self.workspaceName = workspaceName
        self.repo = repo
        self.prNumber = prNumber
        self.prURL = prURL
        self.nodeID = nodeID
        self.replyText = replyText
        self.hasCodeChange = hasCodeChange
        self.commitDescription = commitDescription
        self.commitRef = commitRef
        self.commentMetadata = commentMetadata
        self.status = .pending
        self.createdAt = Date()
    }
}

/// Snapshot of GitHub comment data embedded in a PRDraft.
/// Populated from a StoredComment when a draft is created; see DraftManager.
struct CommentMetadata: Sendable {
    let author: String
    let body: String
    let path: String?
    let line: Int?
    let commentID: Int
}

enum DraftStatus: Sendable, Equatable {
    case pending
    case approved
    case sent
    case failed(String)
}
