import Foundation

@MainActor @Observable
final class DraftManager {
    var drafts: [PRDraft] = []

    func addDraft(from body: DraftPostBody, workspace: String, monitor: PRMonitorState) {
        // Skip if a draft already exists for this comment in this workspace
        if drafts.contains(where: { $0.workspaceName == workspace && $0.nodeID == body.nodeID }) {
            return
        }

        let stored = monitor.storedComments[body.nodeID]
        let metadata = CommentMetadata(
            author: stored?.author ?? "unknown",
            body: stored?.body ?? "",
            path: stored?.path,
            line: stored?.line,
            commentID: stored?.commentID ?? 0
        )
        let draft = PRDraft(
            workspaceName: workspace,
            repo: monitor.repo,
            prNumber: monitor.prNumber,
            prURL: monitor.prURL,
            nodeID: body.nodeID,
            replyText: body.replyText,
            hasCodeChange: body.hasCodeChange,
            commitDescription: body.commitDescription,
            commitRef: body.commitRef,
            commentMetadata: metadata
        )
        drafts.append(draft)
    }

    func drafts(for workspace: String) -> [PRDraft] {
        drafts.filter { $0.workspaceName == workspace }
    }

    func pendingDrafts(for workspace: String) -> [PRDraft] {
        drafts.filter { $0.workspaceName == workspace && $0.status == .pending }
    }

    func dismiss(draftID: UUID) {
        drafts.removeAll { $0.id == draftID }
    }
}
