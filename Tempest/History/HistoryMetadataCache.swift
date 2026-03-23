import Foundation

/// Lightweight JSON-file metadata cache for Claude Code session files.
/// Scans `~/.claude/projects/` directories, stats JSONL files, reads the first ~20 lines
/// for metadata, and persists to a JSON cache file.
final class HistoryMetadataCache: @unchecked Sendable {

    private let claudeDir: URL
    private let cacheFileURL: URL
    private let lock = NSLock()
    private var entries: [String: CachedSession] = [:]
    private var pathIndex: [String: String] = [:]  // filePath -> sessionId

    struct CachedSession: Codable {
        let sessionId: String
        let projectPath: String      // encoded path (dir name)
        let filePath: String         // absolute standardized path to .jsonl
        var fileMtime: Double
        var fileSize: Int
        var firstPrompt: String?
        var createdAt: String?
        var modifiedAt: String?      // derived from file mtime as ISO8601
        var gitBranch: String?
    }

    init(claudeDir: URL? = nil, cacheFileURL: URL? = nil) {
        self.claudeDir = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude")

        if let cacheURL = cacheFileURL {
            self.cacheFileURL = cacheURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first!
            let dir = appSupport.appendingPathComponent("Tempest", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.cacheFileURL = dir.appendingPathComponent("history-cache.json")
        }
    }

    // MARK: - Persistence

    func load() {
        lock.lock()
        defer { lock.unlock() }

        guard let data = try? Data(contentsOf: cacheFileURL),
              let decoded = try? JSONDecoder().decode([String: CachedSession].self, from: data) else {
            return
        }
        entries = decoded
        rebuildPathIndex()
    }

    func save() {
        lock.lock()
        let snapshot = entries
        lock.unlock()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }

        // Ensure parent directory exists
        let dir = cacheFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: cacheFileURL, options: .atomic)
    }

    // MARK: - Scanning

    func scan() {
        // Snapshot existing entries without holding the lock during I/O
        lock.lock()
        let previousEntries = entries
        lock.unlock()

        let projectsDir = claudeDir.appendingPathComponent("projects")
        let fm = FileManager.default

        guard fm.fileExists(atPath: projectsDir.path) else { return }

        let projectDirs: [URL]
        do {
            projectDirs = try fm.contentsOfDirectory(
                at: projectsDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ).filter { url in
                (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }
        } catch {
            return
        }

        var newEntries: [String: CachedSession] = [:]
        var newPathIndex: [String: String] = [:]

        for projectDir in projectDirs {
            let encodedPath = projectDir.lastPathComponent

            let allFiles: [URL]
            do {
                allFiles = try fm.contentsOfDirectory(
                    at: projectDir,
                    includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                )
            } catch {
                continue
            }

            let jsonlFiles = allFiles.filter {
                $0.pathExtension == "jsonl" && $0.lastPathComponent != "sessions-index.json"
            }

            for file in jsonlFiles {
                let sessionId = file.deletingPathExtension().lastPathComponent
                let standardizedPath = file.standardizedFileURL.path

                let resourceValues = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let mtime = resourceValues?.contentModificationDate?.timeIntervalSince1970 ?? 0
                let fileSize = resourceValues?.fileSize ?? 0

                // Check if we already have this entry with same mtime and size
                if let existing = previousEntries[sessionId],
                   existing.fileMtime == mtime,
                   existing.fileSize == fileSize {
                    newEntries[sessionId] = existing
                    newPathIndex[existing.filePath] = sessionId
                    continue
                }

                // New or changed file: read first ~20 lines for metadata
                let metadata = extractMetadata(from: file)

                // Derive modifiedAt from file mtime
                let modifiedAt = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: mtime))

                let entry = CachedSession(
                    sessionId: sessionId,
                    projectPath: encodedPath,
                    filePath: standardizedPath,
                    fileMtime: mtime,
                    fileSize: fileSize,
                    firstPrompt: metadata.firstPrompt,
                    createdAt: metadata.createdAt,
                    modifiedAt: modifiedAt,
                    gitBranch: metadata.gitBranch
                )
                newEntries[sessionId] = entry
                newPathIndex[standardizedPath] = sessionId
            }
        }

        // Swap under the lock
        lock.lock()
        entries = newEntries
        pathIndex = newPathIndex
        lock.unlock()
    }

    // MARK: - Queries

    func sessions(for scope: SearchScope) -> [SessionSummary] {
        lock.lock()
        let snapshot = entries
        lock.unlock()

        let filtered: [CachedSession]
        switch scope {
        case .allProjects:
            filtered = Array(snapshot.values)
        case .project(let path):
            filtered = snapshot.values.filter { $0.projectPath == path }
        }

        return filtered
            .map { entry in
                SessionSummary(
                    id: entry.sessionId,
                    projectPath: entry.projectPath,
                    firstPrompt: entry.firstPrompt,
                    createdAt: entry.createdAt,
                    modifiedAt: entry.modifiedAt,
                    gitBranch: entry.gitBranch
                )
            }
            .sorted { a, b in
                (a.modifiedAt ?? "") > (b.modifiedAt ?? "")
            }
    }

    func filePath(forSessionId id: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }

        guard let entry = entries[id] else { return nil }
        return URL(fileURLWithPath: entry.filePath)
    }

    func session(forFilePath path: String) -> CachedSession? {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }

        guard let sessionId = pathIndex[standardized] else { return nil }
        return entries[sessionId]
    }

    // MARK: - Private

    /// Rebuilds pathIndex from entries. Must be called while holding the lock.
    private func rebuildPathIndex() {
        pathIndex = [:]
        for (sessionId, entry) in entries {
            pathIndex[entry.filePath] = sessionId
        }
    }

    private func extractMetadata(from file: URL) -> (firstPrompt: String?, createdAt: String?, gitBranch: String?) {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return (nil, nil, nil)
        }
        defer { handle.closeFile() }

        // Read up to 256KB to get first ~50 lines (sessions may have long hook preambles)
        let data = handle.readData(ofLength: 262144)
        guard let text = String(data: data, encoding: .utf8) else {
            return (nil, nil, nil)
        }

        let lines = text.components(separatedBy: "\n")
        var firstPrompt: String?
        var createdAt: String?
        var gitBranch: String?

        for (index, line) in lines.enumerated() {
            guard index < 50 else { break }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            guard let result = try? JSONLParser.parseLine(trimmed) else { continue }
            guard case .message(let msg) = result else { continue }

            if createdAt == nil, let ts = msg.timestamp {
                createdAt = ts
            }
            if gitBranch == nil, let branch = msg.gitBranch {
                gitBranch = branch
            }
            if firstPrompt == nil, msg.type == "user", let text = msg.textContent,
               !text.trimmingCharacters(in: .whitespaces).hasPrefix("<") {
                // Skip machine-generated user messages (hooks, commands, tool results)
                // which are wrapped in XML-like tags: <local-command-caveat>, <bash-input>,
                // <command-name>, <command-message>, etc.
                // Real human prompts are plain text.
                firstPrompt = text
            }

            // If we have all metadata, stop early
            if firstPrompt != nil && createdAt != nil && gitBranch != nil {
                break
            }
        }

        return (firstPrompt, createdAt, gitBranch)
    }
}
