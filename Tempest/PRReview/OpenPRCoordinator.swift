import Foundation

@MainActor
final class OpenPRCoordinator {
    private let manager: WorkspaceManager
    private let pathResolver = PathResolver()

    init(manager: WorkspaceManager) {
        self.manager = manager
    }

    // MARK: - Public API

    /// Push and create a draft PR. Returns the PR URL.
    func openPR(workspace: TempestWorkspace, repo: SourceRepo, bookmarkName: String?) async throws -> String {
        let vcsType = manager.vcsType(for: repo)

        if vcsType == .jj, let bookmark = bookmarkName {
            try await pushJJ(workspace: workspace, bookmarkName: bookmark)
        } else {
            try await pushGit(workspace: workspace)
        }

        let prURL = try await createDraftPR(workspace: workspace, repo: repo, bookmarkName: bookmarkName)
        return prURL
    }

    /// Push updated changes for an existing PR (no PR creation).
    func updatePR(workspace: TempestWorkspace, repo: SourceRepo, bookmarkName: String?) async throws {
        let vcsType = manager.vcsType(for: repo)

        if vcsType == .jj, let bookmark = bookmarkName {
            try await pushJJ(workspace: workspace, bookmarkName: bookmark)
        } else {
            try await pushGit(workspace: workspace)
        }
    }

    // MARK: - Private: Push

    private func pushJJ(workspace: TempestWorkspace, bookmarkName: String) async throws {
        let jjPath = try pathResolver.resolve(binary: "jj", configuredPath: manager.config.jjPath)

        // Set bookmark on current change
        try await runCommand(jjPath, args: ["bookmark", "set", bookmarkName], in: workspace.path)

        // Track remote bookmark (ignore "already tracked" errors)
        do {
            try await runCommand(jjPath, args: ["bookmark", "track", "\(bookmarkName)@origin"], in: workspace.path)
        } catch let error as TempestError {
            if case .commandFailed(_, _, let stderr) = error,
               stderr.lowercased().contains("already tracked") {
                // Expected if previously tracked — continue
            } else {
                throw error
            }
        }

        // Push
        try await runCommand(jjPath, args: ["git", "push", "-b", bookmarkName], in: workspace.path)
    }

    private func pushGit(workspace: TempestWorkspace) async throws {
        let gitPath = try pathResolver.resolve(binary: "git", configuredPath: manager.config.gitPath)
        try await runCommand(gitPath, args: ["push", "-u", "origin", "HEAD"], in: workspace.path)
    }

    // MARK: - Private: Create PR

    private func createDraftPR(workspace: TempestWorkspace, repo: SourceRepo, bookmarkName: String? = nil) async throws -> String {
        // Resolve GitHub remote
        let gitPath = try pathResolver.resolve(binary: "git", configuredPath: manager.config.gitPath)
        let remoteURL = try await runCommand(gitPath, args: ["remote", "get-url", "origin"], in: repo.path)

        guard let ownerRepo = PRReviewCoordinator.parseGitHubRemote(remoteURL) else {
            throw TempestError.commandFailed(
                command: "git remote", exitCode: 1,
                stderr: "Could not parse GitHub remote from '\(remoteURL)'"
            )
        }

        // Create draft PR
        let ghPath: String
        do {
            ghPath = try pathResolver.resolve(binary: "gh", configuredPath: manager.config.ghPath)
        } catch {
            throw TempestError.ghNotFound
        }

        var args = ["pr", "create", "--draft", "--fill", "--repo", ownerRepo]

        // For jj worktrees, specify the head branch explicitly since the worktree
        // directory doesn't have a .git directory for gh to detect the current branch.
        if let bookmark = bookmarkName {
            args += ["--head", bookmark]
        }

        // Run gh from repo.path (which has .git) rather than the workspace path,
        // since jj worktrees don't have a .git directory.
        let prURL = try await runCommand(ghPath, args: args, in: repo.path)
        return prURL
    }

    // MARK: - Private: Shell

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
