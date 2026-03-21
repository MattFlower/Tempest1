import Foundation

enum WorkspaceStatus: Equatable {
    case idle
    case running
    case exited
    case error(String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}
