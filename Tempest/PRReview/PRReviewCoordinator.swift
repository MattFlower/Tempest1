import Foundation

@MainActor
final class PRReviewCoordinator {
    private let manager: WorkspaceManager
    private let pathResolver = PathResolver()

    init(manager: WorkspaceManager) {
        self.manager = manager
    }

    // MARK: - Public API

    /// Run the full PR review flow: fetch metadata, create workspace, attach recipe.
    /// Returns the workspace ID to select, or throws on failure.
    func startReview(prNumber: Int, repo: SourceRepo) async throws -> UUID {
        // Check for existing workspace
        let repoWorkspaces = manager.workspaces(for: repo)
        if let existing = Self.findExistingPRWorkspace(number: prNumber, in: repoWorkspaces) {
            return existing.id
        }

        // Resolve GitHub remote
        let remoteURL = try await resolveGitHubRemote(for: repo)
        guard let ownerRepo = Self.parseGitHubRemote(remoteURL) else {
            throw TempestError.commandFailed(
                command: "gh", exitCode: 1,
                stderr: "Could not parse GitHub remote from '\(remoteURL)'"
            )
        }

        // Fetch PR metadata
        let prInfo = try await fetchPRInfo(number: prNumber, ownerRepo: ownerRepo)

        // Fetch the remote branch
        try await fetchBranch(prInfo.headRefName, for: repo)

        // Create workspace
        try await manager.createWorkspace(
            name: prInfo.workspaceName,
            for: repo,
            branch: prInfo.headRefName,
            useExistingBranch: true
        )

        // Find the newly created workspace
        guard let newWorkspace = manager.workspaces.first(where: { $0.name == prInfo.workspaceName }) else {
            throw TempestError.workspaceNotFound(name: prInfo.workspaceName)
        }

        // Attach pane recipe
        let recipe = PaneRecipe.prReview(browserURL: prInfo.url)
        manager.paneRecipes[newWorkspace.path.path] = recipe

        return newWorkspace.id
    }

    // MARK: - GitHub Remote Parsing

    /// Parse `owner/repo` from a GitHub remote URL.
    /// Supports HTTPS (`https://github.com/owner/repo.git`) and SSH (`git@github.com:owner/repo.git`).
    static func parseGitHubRemote(_ remote: String) -> String? {
        let trimmed = remote.trimmingCharacters(in: .whitespacesAndNewlines)

        // HTTPS: https://github.com/owner/repo.git
        if trimmed.contains("github.com/") {
            guard let url = URL(string: trimmed) else { return nil }
            let components = url.pathComponents.filter { $0 != "/" }
            guard components.count >= 2 else { return nil }
            let owner = components[0]
            let repo = components[1].replacingOccurrences(of: ".git", with: "")
            return "\(owner)/\(repo)"
        }

        // SSH: git@github.com:owner/repo.git
        if trimmed.contains("github.com:") {
            let parts = trimmed.split(separator: ":").map(String.init)
            guard parts.count == 2 else { return nil }
            let path = parts[1].replacingOccurrences(of: ".git", with: "")
            return path
        }

        return nil
    }

    /// Find an existing workspace for a PR number by name prefix match.
    static func findExistingPRWorkspace(number: Int, in workspaces: [TempestWorkspace]) -> TempestWorkspace? {
        let prefix = "pr-\(number)-"
        return workspaces.first { $0.name.hasPrefix(prefix) }
    }

    // MARK: - Private: Shell Commands

    private func resolveGitHubRemote(for repo: SourceRepo) async throws -> String {
        let gitPath = try resolveGit(for: repo)
        return try await runCommand(gitPath, args: ["remote", "get-url", "origin"], in: repo.path)
    }

    private func fetchBranch(_ branch: String, for repo: SourceRepo) async throws {
        if manager.vcsType(for: repo) == .jj {
            let jjPath = try pathResolver.resolve(binary: "jj", configuredPath: manager.config.jjPath)
            try await runCommand(jjPath, args: ["git", "fetch", "-b", branch], in: repo.path)
        } else {
            let gitPath = try resolveGit(for: repo)
            try await runCommand(gitPath, args: ["fetch", "origin", branch], in: repo.path)
        }
    }

    private func fetchPRInfo(number: Int, ownerRepo: String) async throws -> GitHubPRInfo {
        let ghPath: String
        do {
            ghPath = try pathResolver.resolve(binary: "gh", configuredPath: manager.config.ghPath)
        } catch {
            throw TempestError.ghNotFound
        }

        let json = try await runCommand(
            ghPath,
            args: ["pr", "view", "\(number)", "--repo", ownerRepo, "--json", "title,headRefName,url"],
            in: URL(fileURLWithPath: NSHomeDirectory())
        )
        return try GitHubPRInfo.parse(from: json, number: number)
    }

    private func resolveGit(for repo: SourceRepo) throws -> String {
        // Both git and jj (co-located) repos use git for remote operations
        return try pathResolver.resolve(binary: "git", configuredPath: manager.config.gitPath)
    }

    @discardableResult
    private func runCommand(_ binary: String, args: [String], in directory: URL) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binary)
                process.arguments = args
                process.currentDirectoryPath = directory.path

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()

                    let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                    let stderr = String(data: stderrData, encoding: .utf8) ?? ""

                    if process.terminationStatus != 0 {
                        continuation.resume(throwing: TempestError.commandFailed(
                            command: "\(binary) \(args.joined(separator: " "))",
                            exitCode: process.terminationStatus,
                            stderr: stderr
                        ))
                    } else {
                        continuation.resume(returning: stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
