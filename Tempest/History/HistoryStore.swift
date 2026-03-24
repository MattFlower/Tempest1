import Foundation
import SwiftUI

// MARK: - Environment Key

private struct HistoryStoreKey: EnvironmentKey {
    static let defaultValue: HistoryStore? = nil
}

extension EnvironmentValues {
    var historyStore: HistoryStore? {
        get { self[HistoryStoreKey.self] }
        set { self[HistoryStoreKey.self] = newValue }
    }
}

/// Unified facade for browsing and searching Claude Code chat history.
/// Coordinates the metadata cache and ripgrep searcher.
final class HistoryStore: @unchecked Sendable {

    private let cache: HistoryMetadataCache
    private let searcher: RipgrepSearcher
    private let claudeDir: URL
    private var timer: Timer?

    var isSearchAvailable: Bool { searcher.isAvailable }

    init(claudeDir: URL? = nil, cacheFileURL: URL? = nil) {
        self.claudeDir = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude")
        self.cache = HistoryMetadataCache(claudeDir: claudeDir, cacheFileURL: cacheFileURL)
        self.searcher = RipgrepSearcher(claudeDir: claudeDir)
    }

    /// Test-only initializer with explicit dependencies.
    init(cache: HistoryMetadataCache, searcher: RipgrepSearcher) {
        self.claudeDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude")
        self.cache = cache
        self.searcher = searcher
    }

    // MARK: - Session Listing

    func sessions(for scope: SearchScope) -> [SessionSummary] {
        cache.sessions(for: scope)
    }

    // MARK: - Search

    func searchSessions(query: String, scope: SearchScope) async -> [SessionSummary] {
        let filePaths = await searcher.search(query: query, scope: scope)

        var summaries: [SessionSummary] = []
        for path in filePaths {
            if let cached = cache.session(forFilePath: path) {
                summaries.append(SessionSummary(
                    id: cached.sessionId,
                    projectPath: cached.projectPath,
                    firstPrompt: cached.firstPrompt,
                    createdAt: cached.createdAt,
                    modifiedAt: cached.modifiedAt,
                    gitBranch: cached.gitBranch
                ))
            }
        }

        return summaries.sorted { a, b in
            (a.modifiedAt ?? "") > (b.modifiedAt ?? "")
        }
    }

    // MARK: - Messages

    func messages(forSession sessionId: String) async -> [SessionMessage] {
        let fileURL: URL
        if let cachedURL = cache.filePath(forSessionId: sessionId) {
            fileURL = cachedURL
        } else if let foundURL = findSessionFile(sessionId) {
            fileURL = foundURL
        } else {
            return []
        }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                guard let result = try? JSONLParser.parseFile(at: fileURL, fromOffset: 0) else {
                    continuation.resume(returning: [])
                    return
                }

                let messages = result.parsed.enumerated().map { (index, msg) -> SessionMessage in
                    return SessionMessage(
                        id: index,
                        sessionId: sessionId,
                        uuid: msg.uuid,
                        type: msg.type,
                        timestamp: msg.timestamp,
                        messageIndex: index,
                        textContent: msg.textContent,
                        toolCalls: msg.toolCalls,
                        searchableText: msg.searchableText
                    )
                }
                continuation.resume(returning: messages)
            }
        }
    }

    // MARK: - File-Path Search (for Diff View AI Context)

    /// Finds sessions containing tool calls that reference the given file path.
    /// Uses ripgrep to search JSONL files for the file path, then returns matching session summaries.
    func sessionsWithToolCallsForFile(_ filePath: String, scope: SearchScope) async -> [SessionSummary] {
        let fileName = (filePath as NSString).lastPathComponent

        // Search for the filename in JSONL files using ripgrep
        let filePaths = await searcher.search(query: fileName, scope: scope)

        var summaries: [SessionSummary] = []
        for path in filePaths {
            if let cached = cache.session(forFilePath: path) {
                summaries.append(SessionSummary(
                    id: cached.sessionId,
                    projectPath: cached.projectPath,
                    firstPrompt: cached.firstPrompt,
                    createdAt: cached.createdAt,
                    modifiedAt: cached.modifiedAt,
                    gitBranch: cached.gitBranch
                ))
            } else {
                // Cache not yet loaded — derive session info from the file path.
                let fileURL = URL(fileURLWithPath: path)
                let sessionId = fileURL.deletingPathExtension().lastPathComponent
                let projectPath = fileURL.deletingLastPathComponent().lastPathComponent
                summaries.append(SessionSummary(
                    id: sessionId,
                    projectPath: projectPath,
                    firstPrompt: nil,
                    createdAt: nil,
                    modifiedAt: nil,
                    gitBranch: nil
                ))
            }
        }

        return summaries.sorted { a, b in
            (a.modifiedAt ?? "") > (b.modifiedAt ?? "")
        }
    }

    // MARK: - Refresh / Watching

    func refresh() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { [cache] in
                cache.load()
                cache.scan()
                cache.save()
                continuation.resume()
            }
        }
    }

    func startWatching() {
        stopWatching()
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task {
                await self.refresh()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Path Encoding

    static func encodePath(_ path: String) -> String {
        path.replacingOccurrences(of: "/", with: "-")
    }

    // MARK: - Private

    /// Fallback file lookup when the cache hasn't been loaded yet.
    /// Searches all project directories for a matching session JSONL file.
    private func findSessionFile(_ sessionId: String) -> URL? {
        let projectsDir = claudeDir.appendingPathComponent("projects")
        let fm = FileManager.default

        guard let dirs = try? fm.contentsOfDirectory(
            at: projectsDir,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        ) else {
            return nil
        }

        let targetName = "\(sessionId).jsonl"
        for dir in dirs {
            let candidate = dir.appendingPathComponent(targetName)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}
