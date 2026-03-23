import XCTest
@testable import Tempest

final class HistoryDatabaseTests: XCTestCase {

    func testSearchScopeEncoding() {
        let scope = SearchScope.project(id: 1)
        if case .project(let id) = scope {
            XCTAssertEqual(id, 1)
        }

        let allScope = SearchScope.allProjects
        if case .allProjects = allScope {
            // pass
        } else {
            XCTFail("Expected allProjects")
        }
    }

    func testSessionSummaryInit() {
        let summary = SessionSummary(
            id: "abc-123",
            projectId: 1,
            summary: "Fix auth",
            firstPrompt: "The auth is broken",
            messageCount: 42,
            createdAt: "2026-03-22T10:00:00Z",
            modifiedAt: "2026-03-22T11:00:00Z",
            gitBranch: "feature/auth"
        )
        XCTAssertEqual(summary.id, "abc-123")
        XCTAssertEqual(summary.displayTitle, "Fix auth")
    }

    func testSessionSummaryFallsBackToFirstPrompt() {
        let summary = SessionSummary(
            id: "abc-123",
            projectId: 1,
            summary: nil,
            firstPrompt: "Help me fix this",
            messageCount: 5,
            createdAt: nil,
            modifiedAt: nil,
            gitBranch: nil
        )
        XCTAssertEqual(summary.displayTitle, "Help me fix this")
    }

    func testToolCallInfoInit() {
        let tool = ToolCallInfo(name: "Bash", inputSummary: "git status")
        XCTAssertEqual(tool.name, "Bash")
        XCTAssertEqual(tool.inputSummary, "git status")
    }
}

final class HistoryDatabaseSchemaTests: XCTestCase {

    var db: HistoryDatabase!

    override func setUp() async throws {
        db = try HistoryDatabase(path: ":memory:")
    }

    override func tearDown() {
        db = nil
    }

    func testSchemaCreation() throws {
        let sessions = try db.sessions(for: .allProjects)
        XCTAssertTrue(sessions.isEmpty)
    }

    func testInsertAndQueryProject() throws {
        let projectId = try db.insertProject(path: "/Users/test/repo", encodedPath: "-Users-test-repo")
        XCTAssertEqual(projectId, 1)
        let projectId2 = try db.insertProject(path: "/Users/test/repo", encodedPath: "-Users-test-repo")
        XCTAssertEqual(projectId2, 1, "Should return existing ID for duplicate path")
    }

    func testInsertAndQuerySession() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: "Fix bug",
            firstPrompt: "Help", messageCount: 10, createdAt: "2026-03-22T10:00:00Z",
            modifiedAt: "2026-03-22T11:00:00Z", gitBranch: "main",
            sourceFile: "/path/to/file.jsonl", sourceMtime: 1000.0
        )
        let sessions = try db.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].id, "sess-1")
        XCTAssertEqual(sessions[0].summary, "Fix bug")
    }

    func testInsertAndQueryMessages() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: nil, firstPrompt: nil, messageCount: 0,
            createdAt: nil, modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path.jsonl", sourceMtime: 1000.0
        )
        try db.insertMessages([
            (sessionId: "sess-1", uuid: "u1", type: "user", timestamp: "2026-03-22T10:00:00Z",
             messageIndex: 0, textContent: "Fix the auth bug", toolCalls: "[]",
             searchableText: "Fix the auth bug"),
            (sessionId: "sess-1", uuid: "u2", type: "assistant", timestamp: "2026-03-22T10:00:01Z",
             messageIndex: 1, textContent: "Let me look at auth.ts",
             toolCalls: "[{\"name\":\"Read\",\"inputSummary\":\"src/auth.ts\"}]",
             searchableText: "Let me look at auth.ts Read src/auth.ts"),
        ])
        let messages = try db.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].type, "user")
        XCTAssertEqual(messages[1].toolCalls.count, 1)
        XCTAssertEqual(messages[1].toolCalls[0].name, "Read")
    }

    func testFTS5Search() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: "Auth fix", firstPrompt: "Fix auth",
            messageCount: 2, createdAt: "2026-03-22T10:00:00Z", modifiedAt: nil, gitBranch: "main",
            sourceFile: "/path.jsonl", sourceMtime: 1000.0
        )
        try db.insertMessages([
            (sessionId: "sess-1", uuid: "u1", type: "user", timestamp: nil,
             messageIndex: 0, textContent: "Fix the authentication middleware",
             toolCalls: "[]", searchableText: "Fix the authentication middleware"),
        ])
        let results = try db.searchSessions(query: "authentication", scope: .allProjects)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].id, "sess-1")
    }

    func testFTS5PrefixSearch() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: nil, firstPrompt: nil, messageCount: 1,
            createdAt: nil, modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path.jsonl", sourceMtime: 1000.0
        )
        try db.insertMessages([
            (sessionId: "sess-1", uuid: "u1", type: "user", timestamp: nil,
             messageIndex: 0, textContent: "authentication", toolCalls: "[]",
             searchableText: "authentication"),
        ])
        let results = try db.searchSessions(query: "auth*", scope: .allProjects)
        XCTAssertEqual(results.count, 1)
    }

    func testSearchScopeFiltering() throws {
        let proj1 = try db.insertProject(path: "/Users/test/proj1", encodedPath: "-Users-test-proj1")
        let proj2 = try db.insertProject(path: "/Users/test/proj2", encodedPath: "-Users-test-proj2")
        try db.insertSession(
            id: "sess-1", projectId: proj1, summary: "Proj1 session", firstPrompt: nil, messageCount: 1,
            createdAt: nil, modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path1.jsonl", sourceMtime: 1000.0
        )
        try db.insertSession(
            id: "sess-2", projectId: proj2, summary: "Proj2 session", firstPrompt: nil, messageCount: 1,
            createdAt: nil, modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path2.jsonl", sourceMtime: 1000.0
        )
        try db.insertMessages([
            (sessionId: "sess-1", uuid: nil, type: "user", timestamp: nil,
             messageIndex: 0, textContent: "hello world", toolCalls: "[]", searchableText: "hello world"),
            (sessionId: "sess-2", uuid: nil, type: "user", timestamp: nil,
             messageIndex: 0, textContent: "hello world", toolCalls: "[]", searchableText: "hello world"),
        ])
        let allResults = try db.searchSessions(query: "hello", scope: .allProjects)
        XCTAssertEqual(allResults.count, 2)
        let proj1Results = try db.searchSessions(query: "hello", scope: .project(id: proj1))
        XCTAssertEqual(proj1Results.count, 1)
        XCTAssertEqual(proj1Results[0].id, "sess-1")
    }

    func testDeletedSessionsExcluded() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: "Active", firstPrompt: nil, messageCount: 1,
            createdAt: nil, modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path.jsonl", sourceMtime: 1000.0
        )
        try db.markSessionDeleted(id: "sess-1")
        let sessions = try db.sessions(for: .allProjects)
        XCTAssertTrue(sessions.isEmpty)
    }
}
