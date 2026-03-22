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

    /// Create a TerminalViewState configured to resume a specific Claude Code session by ID.
    func createResumeSessionByID(_ sessionID: String, in workspacePath: URL) throws -> TerminalViewState {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let command = buildCommandString(claudePath: claudePath, resumeSessionID: sessionID)
        return makeTerminalState(command: command, workingDirectory: workspacePath.path)
    }

    /// Create a TerminalViewState configured to resume the last Claude Code session.
    func createResumeSession(in workspacePath: URL) throws -> TerminalViewState {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let command = buildCommandString(claudePath: claudePath, resume: true)

        return makeTerminalState(command: command, workingDirectory: workspacePath.path)
    }

    /// Create a TerminalViewState for a general-purpose login shell.
    /// Does NOT use makeTerminalState to avoid exec-wrapping.
    func createShellSession(in workspacePath: URL) -> TerminalViewState {
        return TerminalViewState(
            configSource: .none,
            theme: .default,
            terminalConfiguration: TerminalConfiguration()
                .fontFamily("MenloLGS Nerd Font Mono")
                .fontSize(14)
                .custom("command", "/bin/zsh -l")
                .custom("working-directory", workspacePath.path)
                .custom("term", "xterm-256color")
        )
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

    nonisolated func buildCommandString(claudePath: String, resumeSessionID: String) -> String {
        var parts = [claudePath]
        parts.append("--resume")
        parts.append(resumeSessionID)
        parts.append(contentsOf: config.claudeArgs)
        return parts.joined(separator: " ")
    }

    // MARK: - Private

    private func makeTerminalState(command: String, workingDirectory: String) -> TerminalViewState {
        // Wrap in a login interactive shell so .zshrc/.zprofile are sourced.
        // Without this, launching from the Dock loses all environment customizations.
        // Use exec to replace the shell process with claude (no extra process).
        let wrappedCommand = "/bin/zsh -lic 'exec \(command)'"

        return TerminalViewState(
            configSource: .none,
            theme: .default,
            terminalConfiguration: TerminalConfiguration()
                .fontFamily("MenloLGS Nerd Font Mono")
                .fontSize(14)
                .custom("command", wrappedCommand)
                .custom("working-directory", workingDirectory)
                .custom("term", "xterm-256color")
        )
    }
}
