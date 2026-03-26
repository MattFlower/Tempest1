import Foundation

@MainActor
final class OpenPRCoordinator {
    private let manager: WorkspaceManager
    private let pathResolver = PathResolver()

    init(manager: WorkspaceManager) {
        self.manager = manager
    }

    // MARK: - Public API

    /// Compute the default PR title and body for the given workspace.
    func defaultTitleAndBody(workspace: TempestWorkspace, repo: SourceRepo, bookmarkName: String?) async throws -> (title: String, body: String) {
        let vcsType = manager.vcsType(for: repo)

        if vcsType == .jj, let bookmark = bookmarkName {
            let title = bookmark
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")

            let jjPath = try pathResolver.resolve(binary: "jj", configuredPath: manager.config.jjPath)
            let revision = try await currentChangeIsEmpty(jjPath: jjPath, workspace: workspace) ? "@-" : "@"
            let description = try await runCommand(
                jjPath, args: ["log", "-r", revision, "--no-graph", "-T", "description"], in: workspace.path
            )
            return (title, description)
        } else {
            let gitPath = try pathResolver.resolve(binary: "git", configuredPath: manager.config.gitPath)
            let title = try await runCommand(
                gitPath, args: ["log", "--format=%s", "-1"], in: workspace.path
            )
            let body = try await runCommand(
                gitPath, args: ["log", "--format=%b", "-1"], in: workspace.path
            )
            return (title, body)
        }
    }

    /// Push and create a draft PR. Returns the PR URL.
    func openPR(workspace: TempestWorkspace, repo: SourceRepo, bookmarkName: String?, title: String, body: String) async throws -> String {
        let vcsType = manager.vcsType(for: repo)

        if vcsType == .jj, let bookmark = bookmarkName {
            try await pushJJ(workspace: workspace, bookmarkName: bookmark)
        } else {
            try await pushGit(workspace: workspace)
        }

        let prURL = try await createDraftPR(workspace: workspace, repo: repo, bookmarkName: bookmarkName, title: title, body: body)
        return prURL
    }

    /// Look up the PR URL for the current branch/bookmark using `gh pr view`.
    /// Returns the PR URL string, or throws if no PR exists.
    func lookupPRURL(workspace: TempestWorkspace, repo: SourceRepo) async throws -> String {
        let gitPath = try pathResolver.resolve(binary: "git", configuredPath: manager.config.gitPath)
        let remoteURL = try await runCommand(gitPath, args: ["remote", "get-url", "origin"], in: repo.path)

        guard let ownerRepo = PRReviewCoordinator.parseGitHubRemote(remoteURL) else {
            throw TempestError.commandFailed(
                command: "git remote", exitCode: 1,
                stderr: "Could not parse GitHub remote from '\(remoteURL)'"
            )
        }

        let provider = manager.vcsProvider(for: workspace)
        guard let branch = try await provider?.bookmarkName(for: workspace) else {
            throw TempestError.commandFailed(
                command: "gh pr view", exitCode: 1,
                stderr: "No branch or bookmark found for the current workspace."
            )
        }

        let ghPath: String
        do {
            ghPath = try pathResolver.resolve(binary: "gh", configuredPath: manager.config.ghPath)
        } catch {
            throw TempestError.ghNotFound
        }

        let json = try await runCommand(
            ghPath,
            args: ["pr", "view", branch, "--repo", ownerRepo, "--json", "url"],
            in: repo.path
        )

        guard let data = json.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let url = parsed["url"] as? String else {
            throw TempestError.commandFailed(
                command: "gh pr view", exitCode: 1,
                stderr: "Could not parse PR URL from GitHub CLI output."
            )
        }

        return url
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

        // If the current change is empty, target the parent instead
        let revision = try await currentChangeIsEmpty(jjPath: jjPath, workspace: workspace) ? "@-" : "@"

        // Set bookmark on the target revision
        try await runCommand(jjPath, args: ["bookmark", "set", bookmarkName, "-r", revision], in: workspace.path)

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

    private func createDraftPR(workspace: TempestWorkspace, repo: SourceRepo, bookmarkName: String? = nil, title: String, body: String) async throws -> String {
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

        var args = ["pr", "create", "--draft", "--repo", ownerRepo]

        if let bookmark = bookmarkName {
            // For jj repos: specify --head since jj worktrees lack .git
            args += ["--head", bookmark]
        }

        args += ["--title", title, "--body", body]

        // Run gh from repo.path (which has .git) rather than the workspace path,
        // since jj worktrees don't have a .git directory.
        let prURL = try await runCommand(ghPath, args: args, in: repo.path)
        return prURL
    }

    // MARK: - Private: JJ Helpers

    private func currentChangeIsEmpty(jjPath: String, workspace: TempestWorkspace) async throws -> Bool {
        let output = try await runCommand(jjPath, args: ["log", "-r", "@", "--no-graph", "-T", "empty"], in: workspace.path)
        return output == "true"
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
