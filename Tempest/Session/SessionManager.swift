import Foundation
import GhosttyTerminal

@MainActor @Observable
final class SessionManager {
    private let config: AppConfig
    private let pathResolver = PathResolver()

    init(config: AppConfig) {
        self.config = config
    }

    /// Create a TerminalViewState configured to run a new Claude Code session.
    func createNewSession(in workspacePath: URL) throws -> TerminalViewState {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let command = buildCommandString(claudePath: claudePath, resume: false)
        return makeTerminalState(command: command, workingDirectory: workspacePath.path)
    }

    /// Create a TerminalViewState configured to resume the last Claude Code session.
    func createResumeSession(in workspacePath: URL) throws -> TerminalViewState {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let command = buildCommandString(claudePath: claudePath, resume: true)

        return makeTerminalState(command: command, workingDirectory: workspacePath.path)
    }

    // MARK: - Internal (testable)

    nonisolated func buildCommandString(claudePath: String, resume: Bool) -> String {
        var parts = [claudePath]
        if resume {
            parts.append("-c")
        }
        parts.append(contentsOf: config.claudeArgs)
        return parts.joined(separator: " ")
    }

    // MARK: - Private

    private func makeTerminalState(command: String, workingDirectory: String) -> TerminalViewState {
        TerminalViewState(
            configSource: .none,
            theme: .default,
            terminalConfiguration: TerminalConfiguration()
                .fontFamily("MenloLGS Nerd Font Mono")
                .fontSize(14)
                .custom("command", command)
                .custom("working-directory", workingDirectory)
                .custom("term", "xterm-256color")
        )
    }
}
