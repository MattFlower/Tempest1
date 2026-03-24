import Foundation

enum WorkspaceStatus: Equatable {
    case idle
    case working       // was .running — Claude is actively processing
    case needsInput    // new — Claude waiting for permission or user input
    case exited
    case error(String)

    /// Backwards-compatible alias during migration
    static let running: WorkspaceStatus = .working

    var isRunning: Bool {
        if case .working = self { return true }
        return false
    }

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}
