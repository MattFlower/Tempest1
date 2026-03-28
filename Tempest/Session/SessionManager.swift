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

    /// Create a TerminalViewState for editing a file in neovim.
    /// Uses makeTerminalState to wrap in a login shell with exec.
    func createEditorSession(file: String, line: Int? = nil, in workspacePath: URL) -> TerminalViewState {
        let command = buildEditorCommand(filePath: file, line: line)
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

    nonisolated func buildEditorCommand(filePath: String, line: Int? = nil) -> String {
        let escaped = filePath.replacingOccurrences(of: "'", with: "'\\''")
        if let line {
            return "nvim +\(line) '\(escaped)'"
        }
        return "nvim '\(escaped)'"
    }

    nonisolated func buildCommandString(claudePath: String, resume: Bool, settingsPath: String? = nil) -> String {
        var parts = [claudePath]
        if resume {
            parts.append("-c")
        }
        if let settingsPath {
            parts.append("--settings")
            parts.append(settingsPath)
        }
        parts.append(contentsOf: config.claudeArgs)
        return parts.joined(separator: " ")
    }

    nonisolated func buildCommandString(claudePath: String, resumeSessionID: String, settingsPath: String? = nil) -> String {
        var parts = [claudePath]
        parts.append("--resume")
        parts.append(resumeSessionID)
        if let settingsPath {
            parts.append("--settings")
            parts.append(settingsPath)
        }
        parts.append(contentsOf: config.claudeArgs)
        return parts.joined(separator: " ")
    }

    /// Create a new session with hook settings injected. Returns terminal state and settings file path.
    func createNewHookedSession(in workspacePath: URL) throws -> (TerminalViewState, String) {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let settingsPath = HookSettingsBuilder.writeSettingsFile(
            hookBinaryPath: HookSettingsBuilder.hookBinaryPath,
            socketPath: HookSettingsBuilder.socketPath
        )
        let command = buildCommandString(claudePath: claudePath, resume: false, settingsPath: settingsPath)
        return (makeTerminalState(command: command, workingDirectory: workspacePath.path), settingsPath)
    }

    /// Resume last session with hook settings injected.
    func createResumeHookedSession(in workspacePath: URL) throws -> (TerminalViewState, String) {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let settingsPath = HookSettingsBuilder.writeSettingsFile(
            hookBinaryPath: HookSettingsBuilder.hookBinaryPath,
            socketPath: HookSettingsBuilder.socketPath
        )
        let command = buildCommandString(claudePath: claudePath, resume: true, settingsPath: settingsPath)
        return (makeTerminalState(command: command, workingDirectory: workspacePath.path), settingsPath)
    }

    /// Resume specific session by ID with hook settings injected.
    func createResumeHookedSessionByID(_ sessionID: String, in workspacePath: URL) throws -> (TerminalViewState, String) {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let settingsPath = HookSettingsBuilder.writeSettingsFile(
            hookBinaryPath: HookSettingsBuilder.hookBinaryPath,
            socketPath: HookSettingsBuilder.socketPath
        )
        let command = buildCommandString(claudePath: claudePath, resumeSessionID: sessionID, settingsPath: settingsPath)
        return (makeTerminalState(command: command, workingDirectory: workspacePath.path), settingsPath)
    }

    func cleanupSettingsFile(at path: String?) {
        guard let path else { return }
        HookSettingsBuilder.cleanupSettingsFile(at: path)
    }

    /// Create a new session with hooks AND channel MCP server for PR monitoring.
    func createNewChannelSession(workspaceName: String, in workspacePath: URL) throws -> (TerminalViewState, String) {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let settingsPath = ChannelSettingsBuilder.writeSettingsFile(
            hookBinaryPath: HookSettingsBuilder.hookBinaryPath,
            socketPath: HookSettingsBuilder.socketPath,
            channelSocketPath: ChannelSettingsBuilder.channelSocketPath,
            workspaceName: workspaceName
        )
        var command = buildCommandString(claudePath: claudePath, resume: false, settingsPath: settingsPath)
        command += " --dangerously-load-development-channels server:tempest-pr"
        return (makeTerminalState(command: command, workingDirectory: workspacePath.path), settingsPath)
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
