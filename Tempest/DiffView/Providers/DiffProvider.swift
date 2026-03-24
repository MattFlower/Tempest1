import Foundation

protocol DiffProvider: Sendable {
    func fetchDiff(for workspace: TempestWorkspace) async throws -> DiffSet
}

/// Fetches diffs from VCSProvider and parses unified diff format into structured models.
struct VCSDiffProvider: DiffProvider {
    let vcsProvider: VCSProvider

    func fetchDiff(for workspace: TempestWorkspace) async throws -> DiffSet {
        let rawDiff = try await vcsProvider.diff(for: workspace)
        let files = UnifiedDiffParser.parse(rawDiff)
        return DiffSet(files: files, timestamp: Date())
    }
}

// MARK: - Unified Diff Parser

enum UnifiedDiffParser {

    static func parse(_ diff: String) -> [FileDiff] {
        let lines = diff.components(separatedBy: "\n")
        var files: [FileDiff] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]

            // Look for file boundary: "diff --git a/path b/path" or jj's "diff --git a/path b/path"
            if line.hasPrefix("diff --git ") {
                let (fileDiff, nextIndex) = parseFileDiff(lines: lines, startIndex: i)
                if let fileDiff {
                    files.append(fileDiff)
                }
                i = nextIndex
            } else {
                i += 1
            }
        }

        return files
    }

    private static func parseFileDiff(lines: [String], startIndex: Int) -> (FileDiff?, Int) {
        let diffLine = lines[startIndex]
        var i = startIndex + 1

        // Extract file paths from "diff --git a/path b/path"
        let (oldPath, newPath) = extractPaths(from: diffLine)
        var status: FileChangeStatus = .modified
        var rawDiffLines: [String] = [diffLine]

        // Process header lines (index, ---, +++, new file mode, deleted file mode, rename from/to)
        while i < lines.count {
            let line = lines[i]

            if line.hasPrefix("diff --git ") {
                break
            }

            rawDiffLines.append(line)

            if line.hasPrefix("new file mode") {
                status = .added
            } else if line.hasPrefix("deleted file mode") {
                status = .deleted
            } else if line.hasPrefix("rename from ") {
                let from = String(line.dropFirst("rename from ".count))
                status = .renamed(from: from)
            } else if line.hasPrefix("@@") {
                // Start of hunks — parse them
                let (hunks, nextIndex) = parseHunks(lines: lines, startIndex: i)
                for hi in i..<nextIndex {
                    if hi >= rawDiffLines.count + startIndex {
                        rawDiffLines.append(lines[hi])
                    }
                }
                // Collect remaining raw lines up to nextIndex
                let remainingRaw = lines[i..<nextIndex].joined(separator: "\n")
                let fullRaw = rawDiffLines.dropLast().joined(separator: "\n") + "\n" + remainingRaw

                let path = newPath ?? oldPath ?? "unknown"
                return (FileDiff(path: path, status: status, hunks: hunks, rawDiff: fullRaw), nextIndex)
            }

            i += 1
        }

        // File with no hunks (e.g., binary file, permission change)
        let path = newPath ?? oldPath ?? "unknown"
        let rawDiff = rawDiffLines.joined(separator: "\n")
        return (FileDiff(path: path, status: status, hunks: [], rawDiff: rawDiff), i)
    }

    private static func parseHunks(lines: [String], startIndex: Int) -> ([Hunk], Int) {
        var hunks: [Hunk] = []
        var i = startIndex

        while i < lines.count {
            let line = lines[i]

            if line.hasPrefix("diff --git ") {
                break
            }

            if line.hasPrefix("@@") {
                let (hunk, nextIndex) = parseOneHunk(lines: lines, startIndex: i)
                hunks.append(hunk)
                i = nextIndex
            } else {
                i += 1
            }
        }

        return (hunks, i)
    }

    private static func parseOneHunk(lines: [String], startIndex: Int) -> (Hunk, Int) {
        let header = lines[startIndex]
        var diffLines: [DiffLine] = []
        var i = startIndex + 1

        // Parse line numbers from header: @@ -old,count +new,count @@
        let (oldStart, newStart) = parseHunkHeader(header)
        var oldLine = oldStart
        var newLine = newStart

        while i < lines.count {
            let line = lines[i]

            if line.hasPrefix("diff --git ") || line.hasPrefix("@@") {
                break
            }

            if line.hasPrefix("-") {
                diffLines.append(DiffLine(type: .deletion, content: String(line.dropFirst()), oldLineNumber: oldLine, newLineNumber: nil))
                oldLine += 1
            } else if line.hasPrefix("+") {
                diffLines.append(DiffLine(type: .addition, content: String(line.dropFirst()), oldLineNumber: nil, newLineNumber: newLine))
                newLine += 1
            } else if line.hasPrefix(" ") || line.isEmpty {
                let content = line.isEmpty ? "" : String(line.dropFirst())
                diffLines.append(DiffLine(type: .context, content: content, oldLineNumber: oldLine, newLineNumber: newLine))
                oldLine += 1
                newLine += 1
            } else if line.hasPrefix("\\") {
                // "\ No newline at end of file" — skip
            } else {
                // Unknown line format — treat as context
                diffLines.append(DiffLine(type: .context, content: line, oldLineNumber: oldLine, newLineNumber: newLine))
                oldLine += 1
                newLine += 1
            }

            i += 1
        }

        return (Hunk(header: header, lines: diffLines), i)
    }

    private static func parseHunkHeader(_ header: String) -> (oldStart: Int, newStart: Int) {
        // @@ -10,5 +10,7 @@ optional context
        let pattern = #"@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)) else {
            return (1, 1)
        }

        let oldStart = Int(header[Range(match.range(at: 1), in: header)!]) ?? 1
        let newStart = Int(header[Range(match.range(at: 2), in: header)!]) ?? 1
        return (oldStart, newStart)
    }

    private static func extractPaths(from diffLine: String) -> (old: String?, new: String?) {
        // "diff --git a/path/to/file b/path/to/file"
        let stripped = diffLine.replacingOccurrences(of: "diff --git ", with: "")
        let parts = stripped.components(separatedBy: " b/")
        guard parts.count >= 2 else { return (nil, nil) }
        let oldPath = String(parts[0].dropFirst(2)) // Remove "a/"
        let newPath = parts[1]
        return (oldPath, newPath)
    }
}
