import Foundation

final class GitProvider: VCSProvider, @unchecked Sendable {
    let repoPath: URL
    let vcsType: VCSType = .git
    private let pathResolver = PathResolver()
    private let configuredGitPath: String?

    init(repoPath: URL, configuredGitPath: String? = nil) {
        self.repoPath = repoPath
        self.configuredGitPath = configuredGitPath
    }

    func createWorkspace(name: String, at path: URL, branch: String?, useExistingBranch: Bool = false) async throws -> TempestWorkspace {
        let branchName = branch ?? name
        if useExistingBranch {
            try await runGit(
                args: ["worktree", "add", path.path, branchName],
                in: repoPath
            )
        } else {
            try await runGit(
                args: ["worktree", "add", path.path, "-b", branchName],
                in: repoPath
            )
        }
        return TempestWorkspace(name: name, path: path, sourceRepo: repoPath)
    }

    func listWorkspaceNames() async throws -> [String] {
        let output = try await runGit(
            args: ["worktree", "list", "--porcelain"],
            in: repoPath
        )
        return parseWorktreeList(output)
    }

    func archiveWorkspace(_ workspace: TempestWorkspace) async throws {
        guard workspace.path != repoPath else {
            throw TempestError.cannotArchiveMainWorktree
        }
        try await runGit(
            args: ["worktree", "remove", "--force", workspace.path.path],
            in: repoPath
        )
    }

    func diff(for workspace: TempestWorkspace, contextLines: Int = 50, scope: DiffScope = .currentChange) async throws -> String {
        switch scope {
        case .currentChange:
            return try await runGit(args: ["diff", "-U\(contextLines)"], in: workspace.path)
        case .sinceTrunk:
            let mainBranch = try await detectMainBranch(in: workspace.path)
            let mergeBase = try await runGit(
                args: ["merge-base", "HEAD", mainBranch],
                in: workspace.path
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            return try await runGit(args: ["diff", mergeBase, "-U\(contextLines)"], in: workspace.path)
        case .singleCommit(let ref):
            return try await runGit(args: ["diff", "\(ref)^..\(ref)", "-U\(contextLines)"], in: workspace.path)
        }
    }

    private func detectMainBranch(in directory: URL) async throws -> String {
        for candidate in ["main", "master"] {
            do {
                try await runGit(args: ["rev-parse", "--verify", candidate], in: directory)
                return candidate
            } catch { continue }
        }
        return "main"
    }

    func status(for workspace: TempestWorkspace) async throws -> String {
        try await runGit(args: ["log", "--oneline", "-5"], in: workspace.path)
    }

    func bookmarkName(for workspace: TempestWorkspace) async throws -> String? {
        let output = try await runGit(args: ["rev-parse", "--abbrev-ref", "HEAD"], in: workspace.path)
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "HEAD" ? nil : trimmed
    }

    func diffStats(for workspace: TempestWorkspace) async throws -> DiffStats {
        let baseBranch = try await detectBaseBranch(in: workspace.path)
        let output = try await runGit(args: ["diff", "--stat", baseBranch], in: workspace.path)
        return Self.parseDiffStatSummary(output)
    }

    private func detectBaseBranch(in directory: URL) async throws -> String {
        // Try "main" first, then fall back to "master"
        do {
            try await runGit(args: ["rev-parse", "--verify", "main"], in: directory)
            return "main"
        } catch {
            return "master"
        }
    }

    static func parseDiffStatSummary(_ output: String) -> DiffStats {
        guard let lastLine = output.split(separator: "\n").last.map(String.init) else {
            return DiffStats(additions: 0, deletions: 0)
        }

        var additions = 0
        var deletions = 0

        if let range = lastLine.range(of: #"(\d+) insertion"#, options: .regularExpression) {
            let numStr = lastLine[range].prefix(while: { $0.isNumber })
            additions = Int(numStr) ?? 0
        }
        if let range = lastLine.range(of: #"(\d+) deletion"#, options: .regularExpression) {
            let numStr = lastLine[range].prefix(while: { $0.isNumber })
            deletions = Int(numStr) ?? 0
        }

        return DiffStats(additions: additions, deletions: deletions)
    }

    // MARK: - Parsing

    /// Parse `git worktree list --porcelain` output into workspace names.
    ///
    /// Format: blocks separated by blank lines, each starting with `worktree <path>`.
    /// First block = main worktree (returned as "default").
    /// Subsequent blocks: branch name from `branch refs/heads/<name>`, or
    /// last path component of worktree path if detached.
    /// The `detached` keyword line should be ignored (not treated as a branch name).
    func parseWorktreeList(_ output: String) -> [String] {
        let blocks = output.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var names: [String] = []

        for (index, block) in blocks.enumerated() {
            if index == 0 {
                names.append("default")
                continue
            }

            let lines = block.split(separator: "\n").map(String.init)

            // Look for "branch refs/heads/<name>"
            if let branchLine = lines.first(where: { $0.hasPrefix("branch refs/heads/") }) {
                let branchName = String(branchLine.dropFirst("branch refs/heads/".count))
                names.append(branchName)
            } else {
                // Detached HEAD — use last path component of worktree path
                if let worktreeLine = lines.first(where: { $0.hasPrefix("worktree ") }) {
                    let path = String(worktreeLine.dropFirst("worktree ".count))
                    let lastComponent = URL(fileURLWithPath: path).lastPathComponent
                    names.append(lastComponent)
                }
            }
        }

        return names
    }

    // MARK: - Private

    @discardableResult
    private func runGit(args: [String], in directory: URL) async throws -> String {
        let gitPath: String
        do {
            gitPath = try pathResolver.resolve(binary: "git", configuredPath: configuredGitPath)
        } catch {
            throw TempestError.gitNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: gitPath)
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
                            command: "git \(args.joined(separator: " "))",
                            exitCode: process.terminationStatus,
                            stderr: stderr
                        ))
                    } else {
                        continuation.resume(returning: stdout)
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
