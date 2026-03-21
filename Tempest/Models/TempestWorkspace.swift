import Foundation

struct TempestWorkspace: Identifiable {
    let id: UUID
    let name: String
    let path: URL
    let sourceRepo: URL
    let createdAt: Date
    var status: WorkspaceStatus
    var activeSession: Session?

    init(name: String, path: URL, sourceRepo: URL) {
        self.id = UUID()
        self.name = name
        self.path = path
        self.sourceRepo = sourceRepo
        self.createdAt = Date()
        self.status = .idle
        self.activeSession = nil
    }
}
