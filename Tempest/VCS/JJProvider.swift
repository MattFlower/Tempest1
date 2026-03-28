import Foundation

final class JJProvider: VCSProvider, @unchecked Sendable {
    let repoPath: URL
    let vcsType: VCSType = .jj
    private let pathResolver = PathResolver()
    private let configuredJJPath: String?

    init(repoPath: URL, configuredJJPath: String? = nil) {
        self.repoPath = repoPath
        self.configuredJJPath = configuredJJPath
    }

    func createWorkspace(name: String, at path: URL, branch: String?, useExistingBranch: Bool = false) async throws -> TempestWorkspace {
        try await runJJ(
            args: ["workspace", "add", path.path, "--name", name],
            in: repoPath
        )
        if useExistingBranch, let branch = branch {
            try await runJJ(args: ["git", "fetch", "-b", branch], in: path)
            try await runJJ(args: ["new", "\(branch)@origin"], in: path)
        }
        return TempestWorkspace(name: name, path: path, sourceRepo: repoPath)
    }

    func listWorkspaceNames() async throws -> [String] {
        let output = try await runJJ(
            args: ["workspace", "list"],
            in: repoPath
        )
        // jj workspace list output format: "name: <change-id> <description>"
        return output.split(separator: "\n").compactMap { line in
            let name = String(line.prefix(while: { $0 != ":" })).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
    }

    func archiveWorkspace(_ workspace: TempestWorkspace) async throws {
        try await runJJ(
            args: ["workspace", "forget", workspace.name],
            in: repoPath
        )
        if FileManager.default.fileExists(atPath: workspace.path.path) {
            try FileManager.default.removeItem(at: workspace.path)
        }
    }

    func diff(for workspace: TempestWorkspace, contextLines: Int = 50, scope: DiffScope = .currentChange) async throws -> String {
        var args = ["diff", "--git", "--context", "\(contextLines)"]
        switch scope {
        case .currentChange:
            break
        case .sinceTrunk:
            args += ["--from", "roots(trunk()..@)-"]
        case .singleCommit(let ref):
            args += ["-r", ref]
        }
        return try await runJJ(args: args, in: workspace.path)
    }

    func status(for workspace: TempestWorkspace) async throws -> String {
        try await runJJ(args: ["log", "--limit", "5"], in: workspace.path)
    }

    func bookmarkName(for workspace: TempestWorkspace) async throws -> String? {
        let output = try await runJJ(args: ["log", "-r", "@", "--no-graph", "-T", "bookmarks"], in: workspace.path)
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // May contain multiple bookmarks separated by spaces; return the first
        return trimmed.components(separatedBy: .whitespaces).first
    }

    func diffStats(for workspace: TempestWorkspace) async throws -> DiffStats {
        let output = try await runJJ(args: ["diff", "--stat", "--from", "roots(trunk()..@)-"], in: workspace.path)
        return Self.parseDiffStatSummary(output)
    }

    static func parseDiffStatSummary(_ output: String) -> DiffStats {
        // The last line looks like: "2 files changed, 6 insertions(+), 4 deletions(-)"
        // Or just insertions or just deletions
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

    // MARK: - Private

    @discardableResult
    private func runJJ(args: [String], in directory: URL) async throws -> String {
        let jjPath: String
        do {
            jjPath = try pathResolver.resolve(binary: "jj", configuredPath: configuredJJPath)
        } catch {
            throw TempestError.jjNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: jjPath)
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
                            command: "jj \(args.joined(separator: " "))",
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
