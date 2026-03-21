import Foundation

enum TempestError: LocalizedError {
    case notARepository(path: URL)
    case gitNotYetSupported
    case jjNotFound
    case claudeNotFound
    case workspaceAlreadyExists(name: String)
    case workspaceNotFound(name: String)
    case commandFailed(command: String, exitCode: Int32, stderr: String)

    var errorDescription: String? {
        switch self {
        case .notARepository(let path):
            return "'\(path.path)' is not a jj or git repository."
        case .gitNotYetSupported:
            return "Git repositories are not yet supported. Tempest v1 supports jj only."
        case .jjNotFound:
            return "jj binary not found. Install jj or set jjPath in ~/.config/tempest/config.json."
        case .claudeNotFound:
            return "claude binary not found. Install Claude Code or set claudePath in ~/.config/tempest/config.json."
        case .workspaceAlreadyExists(let name):
            return "Workspace '\(name)' already exists."
        case .workspaceNotFound(let name):
            return "Workspace '\(name)' not found."
        case .commandFailed(let command, let exitCode, let stderr):
            return "Command '\(command)' failed (exit \(exitCode)): \(stderr)"
        }
    }
}
