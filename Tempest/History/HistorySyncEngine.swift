import Foundation

/// Reconciles Claude Code JSONL session files on disk with the local SQLite database.
/// Supports initial import, incremental append, truncation re-import, and deletion detection.
///
/// Thread-safe — all mutable state is guarded by a lock.
final class HistorySyncEngine: @unchecked Sendable {

    private let database: HistoryDatabase
    private let claudeDir: URL
    private let lock = NSLock()
    private var timer: Timer?

    // MARK: - Init

    /// - Parameters:
    ///   - database: The history database to write into.
    ///   - claudeDir: Root Claude directory (defaults to `~/.claude`).
    init(database: HistoryDatabase, claudeDir: URL? = nil) {
        self.database = database
        self.claudeDir = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude")
    }

    // MARK: - Path Encoding / Decoding

    /// Encodes an absolute path for use as a directory name: replaces `/` with `-`.
    static func encodePath(_ path: String) -> String {
        path.replacingOccurrences(of: "/", with: "-")
    }

    /// Decodes a project directory name back to an absolute path.
    /// The encoded form replaces `/` with `-`.
    /// To decode: drop the leading `-`, replace remaining `-` with `/`, prepend `/`.
    static func decodePath(_ encoded: String) -> String {
        var s = encoded
        if s.hasPrefix("-") {
            s = String(s.dropFirst())
        }
        s = s.replacingOccurrences(of: "-", with: "/")
        return "/" + s
    }

    // MARK: - Reconcile

    /// Performs a full reconciliation pass:
    /// 1. Scans project directories
    /// 2. Processes JSONL files (new / incremental / truncated)
    /// 3. Marks deleted sessions
    func reconcile() throws {
        lock.lock()
        defer { lock.unlock() }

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

        // Track all session IDs seen on disk this pass.
        var seenSessionIds = Set<String>()

        for projectDir in projectDirs {
            let encodedPath = projectDir.lastPathComponent
            let decodedPath = Self.decodePath(encodedPath)
            let projectId = try database.insertProject(path: decodedPath, encodedPath: encodedPath)

            // Read sessions-index.json for metadata if present
            let indexMetadata = readSessionsIndex(in: projectDir)

            // Find all .jsonl files (skip sessions-index.json)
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
                seenSessionIds.insert(sessionId)

                let resourceValues = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let mtime = resourceValues?.contentModificationDate?.timeIntervalSince1970 ?? 0
                let fileSize = resourceValues?.fileSize ?? 0

                let existingState = database.sessionSyncState(sourceFile: file.path)

                if let state = existingState {
                    // File already known
                    if mtime == state.mtime {
                        // No change — skip
                        continue
                    }

                    if fileSize < state.offset {
                        // Truncated — wipe and re-import
                        try database.deleteMessages(forSession: sessionId)
                        try importSession(
                            file: file,
                            sessionId: sessionId,
                            projectId: projectId,
                            fromOffset: 0,
                            mtime: mtime,
                            metadata: indexMetadata[sessionId]
                        )
                    } else {
                        // Incremental append — parse from stored offset
                        try importSession(
                            file: file,
                            sessionId: sessionId,
                            projectId: projectId,
                            fromOffset: state.offset,
                            mtime: mtime,
                            metadata: indexMetadata[sessionId]
                        )
                    }
                } else {
                    // New file — full import
                    try importSession(
                        file: file,
                        sessionId: sessionId,
                        projectId: projectId,
                        fromOffset: 0,
                        mtime: mtime,
                        metadata: indexMetadata[sessionId]
                    )
                }
            }
        }

        // Mark sessions not seen on disk as deleted, and hard-delete them
        let allSessions = try database.sessions(for: .allProjects)
        for session in allSessions {
            if !seenSessionIds.contains(session.id) {
                try database.deleteMessages(forSession: session.id)
                try database.deleteSession(id: session.id)
            }
        }
    }

    // MARK: - Watching

    /// Starts a 30-second polling timer that calls `reconcile()`.
    func startWatching() {
        stopWatching()
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            try? self?.reconcile()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Stops the polling timer.
    func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Private

    /// Metadata extracted from `sessions-index.json`.
    private struct IndexEntry {
        let summary: String?
        let firstPrompt: String?
        let messageCount: Int?
        let gitBranch: String?
        let created: String?
        let modified: String?
    }

    /// Reads `sessions-index.json` in a project directory and returns metadata keyed by session ID.
    private func readSessionsIndex(in projectDir: URL) -> [String: IndexEntry] {
        let indexFile = projectDir.appendingPathComponent("sessions-index.json")
        guard let data = try? Data(contentsOf: indexFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["entries"] as? [[String: Any]] else {
            return [:]
        }

        var result: [String: IndexEntry] = [:]
        for entry in entries {
            guard let sessionId = entry["sessionId"] as? String else { continue }
            result[sessionId] = IndexEntry(
                summary: entry["summary"] as? String,
                firstPrompt: entry["firstPrompt"] as? String,
                messageCount: entry["messageCount"] as? Int,
                gitBranch: entry["gitBranch"] as? String,
                created: entry["created"] as? String,
                modified: entry["modified"] as? String
            )
        }
        return result
    }

    /// Imports (or incrementally appends) messages from a JSONL file into the database.
    private func importSession(
        file: URL,
        sessionId: String,
        projectId: Int,
        fromOffset: Int,
        mtime: Double,
        metadata: IndexEntry?
    ) throws {
        let (parsed, endOffset) = try JSONLParser.parseFile(at: file, fromOffset: fromOffset)

        // Determine existing message count for indexing
        let existingMessages = try database.messages(forSession: sessionId)
        let startIndex = existingMessages.count

        // Build message tuples for batch insert
        let encoder = JSONEncoder()
        let messageTuples = parsed.enumerated().map { (i, msg) -> (
            sessionId: String, uuid: String?, type: String, timestamp: String?,
            messageIndex: Int, textContent: String?, toolCalls: String, searchableText: String?
        ) in
            let toolCallsJSON: String
            if msg.toolCalls.isEmpty {
                toolCallsJSON = "[]"
            } else if let data = try? encoder.encode(msg.toolCalls),
                      let str = String(data: data, encoding: .utf8) {
                toolCallsJSON = str
            } else {
                toolCallsJSON = "[]"
            }

            return (
                sessionId: sessionId,
                uuid: msg.uuid,
                type: msg.type,
                timestamp: msg.timestamp,
                messageIndex: startIndex + i,
                textContent: msg.textContent,
                toolCalls: toolCallsJSON,
                searchableText: msg.searchableText
            )
        }

        if !messageTuples.isEmpty {
            try database.insertMessages(messageTuples)
        }

        // Derive session metadata
        let summary = metadata?.summary
        let firstPrompt = metadata?.firstPrompt ?? deriveFirstPrompt(from: parsed, existing: existingMessages)
        let gitBranch = metadata?.gitBranch ?? deriveBranch(from: parsed)
        let totalCount = startIndex + parsed.count
        let createdAt = metadata?.created ?? parsed.first?.timestamp
        let modifiedAt = metadata?.modified ?? parsed.last?.timestamp

        // Upsert session row
        try database.insertSession(
            id: sessionId,
            projectId: projectId,
            summary: summary,
            firstPrompt: firstPrompt,
            messageCount: totalCount,
            createdAt: createdAt,
            modifiedAt: modifiedAt,
            gitBranch: gitBranch,
            sourceFile: file.path,
            sourceMtime: mtime
        )

        // Update offset tracking
        try database.updateSessionOffset(id: sessionId, mtime: mtime, offset: endOffset)
    }

    /// Derives the first user prompt from parsed messages, falling back to existing DB messages.
    private func deriveFirstPrompt(
        from parsed: [JSONLParser.ParsedMessage],
        existing: [SessionMessage]
    ) -> String? {
        // Check existing messages first
        if let first = existing.first(where: { $0.type == "user" }) {
            return first.textContent
        }
        // Then check newly parsed
        return parsed.first(where: { $0.type == "user" })?.textContent
    }

    /// Derives git branch from parsed messages.
    private func deriveBranch(from parsed: [JSONLParser.ParsedMessage]) -> String? {
        parsed.first(where: { $0.gitBranch != nil })?.gitBranch
    }
}
