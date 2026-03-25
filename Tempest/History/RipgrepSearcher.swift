import Foundation

/// Shells out to `rg` (ripgrep) to perform full-text search across Claude Code JSONL session files.
/// Follows the same Process+Pipe pattern as GitProvider.
final class RipgrepSearcher: @unchecked Sendable {

    private let rgPath: String?
    private let claudeDir: URL

    var isAvailable: Bool { rgPath != nil }

    /// Production initializer: finds `rg` via `which rg`.
    init(claudeDir: URL? = nil) {
        self.claudeDir = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude")
        self.rgPath = Self.findRipgrep()
    }

    /// Test-only initializer with explicit rg path.
    init(rgPath: String?, claudeDir: URL) {
        self.rgPath = rgPath
        self.claudeDir = claudeDir
    }

    // MARK: - Search

    /// Searches JSONL files for the given query. Returns unique file paths that contain matches.
    func search(query: String, scope: SearchScope) async -> [String] {
        guard let rgPath else { return [] }

        let searchPath: String
        switch scope {
        case .allProjects:
            searchPath = claudeDir.appendingPathComponent("projects").path
        case .project(let encodedPath):
            searchPath = claudeDir.appendingPathComponent("projects/\(encodedPath)").path
        }

        guard FileManager.default.fileExists(atPath: searchPath) else { return [] }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: rgPath)
                process.arguments = [
                    "--json",
                    "-i",
                    "--max-count", "3",
                    "--glob", "*.jsonl",
                    query,
                    searchPath
                ]

                let stdoutPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = FileHandle.nullDevice

                do {
                    try process.run()

                    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()

                    process.waitUntilExit()

                    let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                    let paths = Self.parseRipgrepJSON(stdout)
                    continuation.resume(returning: paths)
                } catch {
                    continuation.resume(returning: [])
                }
            }
        }
    }

    // MARK: - Private

    /// Finds the `rg` binary using `/usr/bin/which`.
    private static func findRipgrep() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        process.arguments = ["rg"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            // Use a semaphore to wait for exit instead of waitUntilExit(),
            // which pumps the run loop and can cause re-entrant crashes.
            let semaphore = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in semaphore.signal() }
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            semaphore.wait()

            guard process.terminationStatus == 0 else { return nil }

            let path = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let path, !path.isEmpty else { return nil }
            return path
        } catch {
            return nil
        }
    }

    /// Parses ripgrep JSON output and extracts unique file paths from match lines.
    static func parseRipgrepJSON(_ output: String) -> [String] {
        var paths = Set<String>()
        let lines = output.components(separatedBy: "\n")

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard let data = trimmed.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["type"] as? String,
                  type == "match",
                  let dataObj = json["data"] as? [String: Any],
                  let pathObj = dataObj["path"] as? [String: Any],
                  let text = pathObj["text"] as? String else {
                continue
            }
            paths.insert(text)
        }

        return Array(paths).sorted()
    }
}
