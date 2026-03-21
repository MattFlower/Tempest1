import Foundation

struct Session: Identifiable {
    let id: UUID
    let workspacePath: URL
    let startedAt: Date
    var processID: pid_t?
    var exitCode: Int32?

    init(workspacePath: URL) {
        self.id = UUID()
        self.workspacePath = workspacePath
        self.startedAt = Date()
        self.processID = nil
        self.exitCode = nil
    }

    var isRunning: Bool {
        processID != nil && exitCode == nil
    }
}
