import Foundation

final class FileFinder: Sendable {
    let workspacePath: URL

    init(workspacePath: URL) {
        self.workspacePath = workspacePath
    }

    func findFiles() async -> [String] {
        if let vcsFiles = await findViaVCS() {
            return vcsFiles
        }
        return findViaDirectoryScan()
    }

    private func findViaVCS() async -> [String]? {
        let jjDir = workspacePath.appendingPathComponent(".jj")
        if FileManager.default.fileExists(atPath: jjDir.path) {
            if let files = runCommand("jj", args: ["file", "list"], in: workspacePath) {
                return files.map { workspacePath.appendingPathComponent($0).path }
            }
        }

        let gitDir = workspacePath.appendingPathComponent(".git")
        if FileManager.default.fileExists(atPath: gitDir.path) {
            if let files = runCommand("git", args: ["ls-files"], in: workspacePath) {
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
            } else {
                results.append(url.path)
            }
        }

        return results
    }

    static func filter(files: [String], query: String, workspacePath: String = "") -> [String] {
        guard !query.isEmpty else { return files }
        let lowered = query.lowercased()
        return files.filter { path in
            let relative = !workspacePath.isEmpty && path.hasPrefix(workspacePath)
                ? String(path.dropFirst(workspacePath.count + 1))
                : path
            return relative.lowercased().contains(lowered)
        }
    }
}
