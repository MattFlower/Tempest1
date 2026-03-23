import Foundation
import SQLite3
import SwiftUI

// MARK: - Environment Key

private struct HistoryDatabaseKey: EnvironmentKey {
    static let defaultValue: HistoryDatabase? = nil
}

extension EnvironmentValues {
    var historyDatabase: HistoryDatabase? {
        get { self[HistoryDatabaseKey.self] }
        set { self[HistoryDatabaseKey.self] = newValue }
    }
}

/// SQLite-backed storage for Claude Code chat history.
/// All methods are synchronous — callers should run them on background threads.
final class HistoryDatabase: @unchecked Sendable {

    private let db: OpaquePointer
    private let lock = NSLock()

    /// Opens (or creates) the history database at the given path.
    /// Pass ":memory:" for an in-memory database (useful for tests).
    init(path: String = HistoryDatabase.defaultPath) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let handle { sqlite3_close(handle) }
            throw HistoryDatabaseError.openFailed(msg)
        }
        self.db = handle
        try createSchema()
    }

    deinit {
        sqlite3_close(db)
    }

    // MARK: - Default Path

    static let defaultPath: String = {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first!
        let dir = appSupport.appendingPathComponent("Tempest", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.db").path
    }()

    // MARK: - Schema

    private func createSchema() throws {
        let sql = """
        CREATE TABLE IF NOT EXISTS projects (
            id INTEGER PRIMARY KEY,
            path TEXT UNIQUE NOT NULL,
            encoded_path TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS sessions (
            id TEXT PRIMARY KEY,
            project_id INTEGER NOT NULL REFERENCES projects(id),
            summary TEXT,
            first_prompt TEXT,
            message_count INTEGER,
            created_at TEXT,
            modified_at TEXT,
            git_branch TEXT,
            source_file TEXT NOT NULL,
            source_mtime REAL NOT NULL,
            last_imported_offset INTEGER DEFAULT 0,
            is_deleted INTEGER DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS messages (
            id INTEGER PRIMARY KEY,
            session_id TEXT NOT NULL REFERENCES sessions(id),
            uuid TEXT,
            type TEXT NOT NULL,
            timestamp TEXT,
            message_index INTEGER NOT NULL,
            text_content TEXT,
            tool_calls TEXT,
            searchable_text TEXT
        );

        CREATE VIRTUAL TABLE IF NOT EXISTS messages_fts USING fts5(
            searchable_text,
            content='messages',
            content_rowid='id'
        );
        """
        try execute(sql)
    }

    // MARK: - Projects

    /// Inserts a project or returns the existing row ID if the path already exists.
    @discardableResult
    func insertProject(path: String, encodedPath: String) throws -> Int {
        lock.lock()
        defer { lock.unlock() }

        // Try INSERT OR IGNORE first
        let insertSQL = "INSERT OR IGNORE INTO projects (path, encoded_path) VALUES (?, ?)"
        try executeWithBindings(insertSQL) { stmt in
            sqlite3_bind_text(stmt, 1, (path as NSString).utf8String, -1, nil)
            sqlite3_bind_text(stmt, 2, (encodedPath as NSString).utf8String, -1, nil)
        }

        // Now fetch the id
        let selectSQL = "SELECT id FROM projects WHERE path = ?"
        var projectId: Int = 0
        try queryWithBindings(selectSQL, bind: { stmt in
            sqlite3_bind_text(stmt, 1, (path as NSString).utf8String, -1, nil)
        }, read: { stmt in
            projectId = Int(sqlite3_column_int64(stmt, 0))
        })
        return projectId
    }

    /// Returns the project ID for a given encoded path, or nil if not found.
    func projectId(forEncodedPath encodedPath: String) -> Int? {
        lock.lock()
        defer { lock.unlock() }

        let sql = "SELECT id FROM projects WHERE encoded_path = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, (encodedPath as NSString).utf8String, -1, nil)

        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return nil
    }

    // MARK: - Sessions

    /// Inserts or replaces a session row.
    func insertSession(
        id: String,
        projectId: Int,
        summary: String?,
        firstPrompt: String?,
        messageCount: Int,
        createdAt: String?,
        modifiedAt: String?,
        gitBranch: String?,
        sourceFile: String,
        sourceMtime: Double
    ) throws {
        lock.lock()
        defer { lock.unlock() }

        let sql = """
        INSERT OR REPLACE INTO sessions
            (id, project_id, summary, first_prompt, message_count, created_at, modified_at,
             git_branch, source_file, source_mtime)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        try executeWithBindings(sql) { stmt in
            sqlite3_bind_text(stmt, 1, (id as NSString).utf8String, -1, nil)
            sqlite3_bind_int64(stmt, 2, Int64(projectId))
            bindOptionalText(stmt, index: 3, value: summary)
            bindOptionalText(stmt, index: 4, value: firstPrompt)
            sqlite3_bind_int(stmt, 5, Int32(messageCount))
            bindOptionalText(stmt, index: 6, value: createdAt)
            bindOptionalText(stmt, index: 7, value: modifiedAt)
            bindOptionalText(stmt, index: 8, value: gitBranch)
            sqlite3_bind_text(stmt, 9, (sourceFile as NSString).utf8String, -1, nil)
            sqlite3_bind_double(stmt, 10, sourceMtime)
        }
    }

    // MARK: - Messages

    /// Batch inserts messages within a transaction, also populating the FTS index.
    func insertMessages(
        _ messages: [(
            sessionId: String, uuid: String?, type: String, timestamp: String?,
            messageIndex: Int, textContent: String?, toolCalls: String,
            searchableText: String?
        )]
    ) throws {
        lock.lock()
        defer { lock.unlock() }

        try executeRaw("BEGIN TRANSACTION")

        do {
            let insertSQL = """
            INSERT INTO messages (session_id, uuid, type, timestamp, message_index, text_content, tool_calls, searchable_text)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """
            let ftsSQL = "INSERT INTO messages_fts(rowid, searchable_text) VALUES (?, ?)"

            for message in messages {
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil) == SQLITE_OK else {
                    throw HistoryDatabaseError.prepareFailed(errorMessage)
                }
                defer { sqlite3_finalize(stmt) }

                sqlite3_bind_text(stmt, 1, (message.sessionId as NSString).utf8String, -1, nil)
                bindOptionalText(stmt, index: 2, value: message.uuid)
                sqlite3_bind_text(stmt, 3, (message.type as NSString).utf8String, -1, nil)
                bindOptionalText(stmt, index: 4, value: message.timestamp)
                sqlite3_bind_int(stmt, 5, Int32(message.messageIndex))
                bindOptionalText(stmt, index: 6, value: message.textContent)
                sqlite3_bind_text(stmt, 7, (message.toolCalls as NSString).utf8String, -1, nil)
                bindOptionalText(stmt, index: 8, value: message.searchableText)

                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw HistoryDatabaseError.stepFailed(errorMessage)
                }

                let rowId = sqlite3_last_insert_rowid(db)

                // Insert into FTS index
                if let searchText = message.searchableText {
                    var ftsStmt: OpaquePointer?
                    guard sqlite3_prepare_v2(db, ftsSQL, -1, &ftsStmt, nil) == SQLITE_OK else {
                        throw HistoryDatabaseError.prepareFailed(errorMessage)
                    }
                    defer { sqlite3_finalize(ftsStmt) }

                    sqlite3_bind_int64(ftsStmt, 1, rowId)
                    sqlite3_bind_text(ftsStmt, 2, (searchText as NSString).utf8String, -1, nil)

                    guard sqlite3_step(ftsStmt) == SQLITE_DONE else {
                        throw HistoryDatabaseError.stepFailed(errorMessage)
                    }
                }
            }

            try executeRaw("COMMIT")
        } catch {
            try? executeRaw("ROLLBACK")
            throw error
        }
    }

    // MARK: - Queries

    /// Returns session summaries, optionally scoped to a project, excluding deleted sessions.
    func sessions(for scope: SearchScope) throws -> [SessionSummary] {
        lock.lock()
        defer { lock.unlock() }

        var results: [SessionSummary] = []

        let sql: String
        switch scope {
        case .allProjects:
            sql = """
            SELECT id, project_id, summary, first_prompt, message_count, created_at, modified_at, git_branch
            FROM sessions WHERE is_deleted = 0 ORDER BY modified_at DESC
            """
        case .project(let id):
            sql = """
            SELECT id, project_id, summary, first_prompt, message_count, created_at, modified_at, git_branch
            FROM sessions WHERE is_deleted = 0 AND project_id = \(id) ORDER BY modified_at DESC
            """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryDatabaseError.prepareFailed(errorMessage)
        }
        defer { sqlite3_finalize(stmt) }

        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(readSessionSummary(from: stmt!))
        }
        return results
    }

    /// Returns all messages for a session, ordered by message_index.
    func messages(forSession sessionId: String) throws -> [SessionMessage] {
        lock.lock()
        defer { lock.unlock() }

        var results: [SessionMessage] = []
        let sql = """
        SELECT id, session_id, uuid, type, timestamp, message_index, text_content, tool_calls, searchable_text
        FROM messages WHERE session_id = ? ORDER BY message_index
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryDatabaseError.prepareFailed(errorMessage)
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, (sessionId as NSString).utf8String, -1, nil)

        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(readSessionMessage(from: stmt!))
        }
        return results
    }

    /// Searches sessions via FTS5, ranked by BM25.
    func searchSessions(query: String, scope: SearchScope) throws -> [SessionSummary] {
        lock.lock()
        defer { lock.unlock() }

        var results: [SessionSummary] = []

        let scopeClause: String
        switch scope {
        case .allProjects:
            scopeClause = ""
        case .project(let id):
            scopeClause = "AND s.project_id = \(id)"
        }

        let sql = """
        SELECT DISTINCT s.id, s.project_id, s.summary, s.first_prompt, s.message_count,
               s.created_at, s.modified_at, s.git_branch
        FROM messages_fts f
        JOIN messages m ON m.id = f.rowid
        JOIN sessions s ON s.id = m.session_id
        WHERE messages_fts MATCH ? AND s.is_deleted = 0 \(scopeClause)
        ORDER BY bm25(messages_fts)
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryDatabaseError.prepareFailed(errorMessage)
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, (query as NSString).utf8String, -1, nil)

        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(readSessionSummary(from: stmt!))
        }
        return results
    }

    /// Searches messages within a specific session via FTS5.
    func searchMessages(query: String, sessionId: String) throws -> [SessionMessage] {
        lock.lock()
        defer { lock.unlock() }

        var results: [SessionMessage] = []

        let sql = """
        SELECT m.id, m.session_id, m.uuid, m.type, m.timestamp, m.message_index,
               m.text_content, m.tool_calls, m.searchable_text
        FROM messages_fts f
        JOIN messages m ON m.id = f.rowid
        WHERE messages_fts MATCH ? AND m.session_id = ?
        ORDER BY bm25(messages_fts)
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryDatabaseError.prepareFailed(errorMessage)
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, (query as NSString).utf8String, -1, nil)
        sqlite3_bind_text(stmt, 2, (sessionId as NSString).utf8String, -1, nil)

        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(readSessionMessage(from: stmt!))
        }
        return results
    }

    /// Deletes all messages (and their FTS entries) for a given session.
    func deleteMessages(forSession sessionId: String) throws {
        lock.lock()
        defer { lock.unlock() }

        // Delete FTS entries first (via rowid join)
        let ftsSQL = """
        DELETE FROM messages_fts WHERE rowid IN (
            SELECT id FROM messages WHERE session_id = ?
        )
        """
        try executeWithBindings(ftsSQL) { stmt in
            sqlite3_bind_text(stmt, 1, (sessionId as NSString).utf8String, -1, nil)
        }

        let msgSQL = "DELETE FROM messages WHERE session_id = ?"
        try executeWithBindings(msgSQL) { stmt in
            sqlite3_bind_text(stmt, 1, (sessionId as NSString).utf8String, -1, nil)
        }
    }

    /// Deletes a session row entirely from the database.
    func deleteSession(id: String) throws {
        lock.lock()
        defer { lock.unlock() }

        let sql = "DELETE FROM sessions WHERE id = ?"
        try executeWithBindings(sql) { stmt in
            sqlite3_bind_text(stmt, 1, (id as NSString).utf8String, -1, nil)
        }
    }

    // MARK: - Session Management

    /// Marks a session as deleted (soft delete).
    func markSessionDeleted(id: String) throws {
        lock.lock()
        defer { lock.unlock() }

        let sql = "UPDATE sessions SET is_deleted = 1 WHERE id = ?"
        try executeWithBindings(sql) { stmt in
            sqlite3_bind_text(stmt, 1, (id as NSString).utf8String, -1, nil)
        }
    }

    /// Updates sync tracking fields for a session.
    func updateSessionOffset(id: String, mtime: Double, offset: Int) throws {
        lock.lock()
        defer { lock.unlock() }

        let sql = "UPDATE sessions SET source_mtime = ?, last_imported_offset = ? WHERE id = ?"
        try executeWithBindings(sql) { stmt in
            sqlite3_bind_double(stmt, 1, mtime)
            sqlite3_bind_int64(stmt, 2, Int64(offset))
            sqlite3_bind_text(stmt, 3, (id as NSString).utf8String, -1, nil)
        }
    }

    /// Returns the sync state for a given source file, if a session exists for it.
    func sessionSyncState(sourceFile: String) -> (mtime: Double, offset: Int)? {
        lock.lock()
        defer { lock.unlock() }

        let sql = "SELECT source_mtime, last_imported_offset FROM sessions WHERE source_file = ? LIMIT 1"
        var result: (mtime: Double, offset: Int)?

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, (sourceFile as NSString).utf8String, -1, nil)

        if sqlite3_step(stmt) == SQLITE_ROW {
            let mtime = sqlite3_column_double(stmt, 0)
            let offset = Int(sqlite3_column_int64(stmt, 1))
            result = (mtime: mtime, offset: offset)
        }
        return result
    }

    // MARK: - Private Helpers

    private var errorMessage: String {
        String(cString: sqlite3_errmsg(db))
    }

    private func execute(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(errMsg)
            throw HistoryDatabaseError.execFailed(msg)
        }
    }

    private func executeRaw(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(errMsg)
            throw HistoryDatabaseError.execFailed(msg)
        }
    }

    private func executeWithBindings(_ sql: String, bind: (OpaquePointer) -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryDatabaseError.prepareFailed(errorMessage)
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt!)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw HistoryDatabaseError.stepFailed(errorMessage)
        }
    }

    private func queryWithBindings(
        _ sql: String,
        bind: (OpaquePointer) -> Void,
        read: (OpaquePointer) -> Void
    ) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw HistoryDatabaseError.prepareFailed(errorMessage)
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt!)
        if sqlite3_step(stmt) == SQLITE_ROW {
            read(stmt!)
        }
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, (value as NSString).utf8String, -1, nil)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func readSessionSummary(from stmt: OpaquePointer) -> SessionSummary {
        SessionSummary(
            id: columnText(stmt, 0) ?? "",
            projectId: Int(sqlite3_column_int64(stmt, 1)),
            summary: columnText(stmt, 2),
            firstPrompt: columnText(stmt, 3),
            messageCount: sqlite3_column_type(stmt, 4) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 4)),
            createdAt: columnText(stmt, 5),
            modifiedAt: columnText(stmt, 6),
            gitBranch: columnText(stmt, 7)
        )
    }

    private func readSessionMessage(from stmt: OpaquePointer) -> SessionMessage {
        let toolCallsJSON = columnText(stmt, 7) ?? "[]"
        let toolCalls: [ToolCallInfo]
        if let data = toolCallsJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([ToolCallInfo].self, from: data) {
            toolCalls = decoded
        } else {
            toolCalls = []
        }

        return SessionMessage(
            id: Int(sqlite3_column_int64(stmt, 0)),
            sessionId: columnText(stmt, 1) ?? "",
            uuid: columnText(stmt, 2),
            type: columnText(stmt, 3) ?? "",
            timestamp: columnText(stmt, 4),
            messageIndex: Int(sqlite3_column_int(stmt, 5)),
            textContent: columnText(stmt, 6),
            toolCalls: toolCalls,
            searchableText: columnText(stmt, 8)
        )
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }
}

// MARK: - Errors

enum HistoryDatabaseError: Error, LocalizedError {
    case openFailed(String)
    case execFailed(String)
    case prepareFailed(String)
    case stepFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open database: \(msg)"
        case .execFailed(let msg): return "SQL execution failed: \(msg)"
        case .prepareFailed(let msg): return "Failed to prepare statement: \(msg)"
        case .stepFailed(let msg): return "Failed to step statement: \(msg)"
        }
    }
}
