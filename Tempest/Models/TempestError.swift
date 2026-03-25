import Foundation

enum TempestError: LocalizedError {
    case notARepository(path: URL)
    case jjNotFound
    case gitNotFound
    case claudeNotFound
    case ghNotFound
    case cannotArchiveMainWorktree
    case workspaceAlreadyExists(name: String)
    case workspaceNotFound(name: String)
    case commandFailed(command: String, exitCode: Int32, stderr: String)

    var errorDescription: String? {
        switch self {
        case .notARepository(let path):
            return "'\(path.path)' is not a jj or git repository."
        case .jjNotFound:
            return "jj binary not found. Install jj or set jjPath in ~/.config/tempest/config.json."
        case .gitNotFound:
            return "git binary not found. Install git or set gitPath in ~/.config/tempest/config.json."
        case .claudeNotFound:
            return "claude binary not found. Install Claude Code or set claudePath in ~/.config/tempest/config.json."
        case .ghNotFound:
            return "GitHub CLI (gh) not found. Install it with 'brew install gh' or set ghPath in ~/.config/tempest/config.json."
        case .cannotArchiveMainWorktree:
            return "Cannot archive the main worktree."
        case .workspaceAlreadyExists(let name):
            return "Workspace '\(name)' already exists."
        case .workspaceNotFound(let name):
            return "Workspace '\(name)' not found."
        case .commandFailed(let command, let exitCode, let stderr):
            return "Command '\(command)' failed (exit \(exitCode)): \(stderr)"
        }
    }
}
