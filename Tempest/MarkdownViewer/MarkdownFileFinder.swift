import Foundation

final class MarkdownFileFinder: Sendable {
    let workspacePath: URL

    init(workspacePath: URL) {
        self.workspacePath = workspacePath
    }

    /// Find all .md files in the workspace.
    /// Tries VCS-based discovery first (jj file list / git ls-files), falls back to directory scan.
    func findMarkdownFiles() async -> [String] {
        if let vcsFiles = await findViaVCS() {
            return vcsFiles
        }
        return findViaDirectoryScan()
    }

    /// Try VCS-based file listing.
    private func findViaVCS() async -> [String]? {
        // Try jj first
        let jjDir = workspacePath.appendingPathComponent(".jj")
        if FileManager.default.fileExists(atPath: jjDir.path) {
            if let files = runCommand("jj", args: ["file", "list"], in: workspacePath) {
                return files.filter { $0.hasSuffix(".md") }
                    .map { workspacePath.appendingPathComponent($0).path }
            }
        }

        // Try git
        let gitDir = workspacePath.appendingPathComponent(".git")
        if FileManager.default.fileExists(atPath: gitDir.path) {
            if let files = runCommand("git", args: ["ls-files", "*.md"], in: workspacePath) {
                return files.map { workspacePath.appendingPathComponent($0).path }
            }
        }

        return nil
    }

    private func runCommand(_ command: String, args: [String], in directory: URL) -> [String]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + args
        process.currentDirectoryURL = directory

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard let output = String(data: data, encoding: .utf8) else { return nil }
            return output.components(separatedBy: "\n").filter { !$0.isEmpty }
        } catch {
            return nil
        }
    }

    /// Fallback: recursive directory scan with hardcoded exclusions.
    private func findViaDirectoryScan() -> [String] {
        let excludedDirs: Set<String> = ["node_modules", ".build", ".git", ".jj", ".svn", "Pods", "DerivedData"]
        var results: [String] = []

        let enumerator = FileManager.default.enumerator(
            at: workspacePath,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        while let url = enumerator?.nextObject() as? URL {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if excludedDirs.contains(url.lastPathComponent) {
                    enumerator?.skipDescendants()
                    continue
                }
            } else if url.pathExtension.lowercased() == "md" {
                results.append(url.path)
            }
        }

        return results
    }

    /// Filter files by a search query (matches filename and relative path, case-insensitive).
    static func filter(files: [String], query: String) -> [String] {
        guard !query.isEmpty else { return files }
        let lowered = query.lowercased()
        return files.filter { path in
            path.lowercased().contains(lowered)
        }
    }
}
