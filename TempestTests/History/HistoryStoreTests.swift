import XCTest
@testable import Tempest

final class HistoryStoreTests: XCTestCase {

    var tempDir: URL!
    var cacheFileURL: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-store-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        cacheFileURL = tempDir.appendingPathComponent("test-cache.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Helpers

    private func createProjectDir(_ encodedPath: String) throws -> URL {
        let dir = tempDir.appendingPathComponent("projects/\(encodedPath)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeSessionFile(in dir: URL, sessionId: String, content: String) throws {
        let file = dir.appendingPathComponent("\(sessionId).jsonl")
        try content.write(to: file, atomically: true, encoding: .utf8)
    }

    private func makeStore() -> HistoryStore {
        HistoryStore(claudeDir: tempDir, cacheFileURL: cacheFileURL)
    }

    // MARK: - Tests

    func testSessionsReturnsFromCache() async throws {
        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Fix the auth bug"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        """)

        let store = makeStore()
        await store.refresh()

        let sessions = store.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].id, "sess-1")
        XCTAssertEqual(sessions[0].firstPrompt, "Fix the auth bug")
    }

    func testSearchSessionsDelegatesToRipgrep() async throws {
        let store = makeStore()
        try XCTSkipUnless(store.isSearchAvailable, "rg not found")

        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Fix the authentication middleware"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1"}
        """)
        try writeSessionFile(in: projectDir, sessionId: "sess-2", content: """
        {"type":"user","message":{"role":"user","content":"Hello world"},"uuid":"u2","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-2"}
        """)

        await store.refresh()

        let results = await store.searchSessions(query: "authentication", scope: .allProjects)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].id, "sess-1")
    }

    func testMessagesLoadsFromJSONL() async throws {
        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Fix the auth bug"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Let me look at the code."}]},"uuid":"u2","timestamp":"2026-03-22T10:00:01Z","sessionId":"sess-1"}
        """)

        let store = makeStore()
        await store.refresh()

        let messages = await store.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].type, "user")
        XCTAssertEqual(messages[0].textContent, "Fix the auth bug")
        XCTAssertEqual(messages[0].id, 0)
        XCTAssertEqual(messages[1].type, "assistant")
        XCTAssertEqual(messages[1].id, 1)
    }

    func testRefreshUpdatesCache() async throws {
        let projectDir = try createProjectDir("-Users-test")

        let store = makeStore()
        await store.refresh()

        // Initially no sessions
        XCTAssertTrue(store.sessions(for: .allProjects).isEmpty)

        // Add a session file
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","sessionId":"sess-1"}
        """)

        await store.refresh()

        XCTAssertEqual(store.sessions(for: .allProjects).count, 1)
    }

    func testMessagesForUnknownSessionReturnsEmpty() async {
        let store = makeStore()
        await store.refresh()

        let messages = await store.messages(forSession: "nonexistent")
        XCTAssertTrue(messages.isEmpty)
    }

    func testFullPipeline_BrowseSearchRetrieve() async throws {
        // 1. Create project structure with JSONL fixture
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test-myapp")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let sessionContent = """
        {"type":"user","message":{"role":"user","content":"Fix the authentication middleware"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"I'll look at the auth code."},{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"src/auth.ts"}}]},"uuid":"u2","timestamp":"2026-03-22T10:00:01Z","sessionId":"sess-1"}
        {"type":"user","message":{"role":"user","content":"Can you fix the token validation?"},"uuid":"u3","timestamp":"2026-03-22T10:00:02Z","sessionId":"sess-1"}
        """
        try sessionContent.write(
            to: projectDir.appendingPathComponent("sess-1.jsonl"),
            atomically: true, encoding: .utf8
        )

        // 2. Create store
        let store = HistoryStore(claudeDir: tempDir, cacheFileURL: cacheFileURL)

        // 3. Refresh
        await store.refresh()

        // 4. Browse sessions
        let sessions = store.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].id, "sess-1")
        XCTAssertEqual(sessions[0].projectPath, "-Users-test-myapp")
        XCTAssertEqual(sessions[0].firstPrompt, "Fix the authentication middleware")
        XCTAssertEqual(sessions[0].gitBranch, "main")

        // 5. Scoped browse
        let scopedSessions = store.sessions(for: .project(path: "-Users-test-myapp"))
        XCTAssertEqual(scopedSessions.count, 1)
        let noSessions = store.sessions(for: .project(path: "-Users-test-other"))
        XCTAssertTrue(noSessions.isEmpty)

        // 6. Search (requires rg on PATH)
        if store.isSearchAvailable {
            let results = await store.searchSessions(query: "authentication", scope: .allProjects)
            XCTAssertEqual(results.count, 1)
            XCTAssertEqual(results[0].id, "sess-1")

            let noResults = await store.searchSessions(query: "xyznonexistent", scope: .allProjects)
            XCTAssertTrue(noResults.isEmpty)
        }

        // 7. Load messages
        let messages = await store.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 3)
        XCTAssertEqual(messages[0].type, "user")
        XCTAssertEqual(messages[0].textContent, "Fix the authentication middleware")
        XCTAssertEqual(messages[1].type, "assistant")
        XCTAssertEqual(messages[1].toolCalls.count, 1)
        XCTAssertEqual(messages[1].toolCalls[0].name, "Read")
        XCTAssertEqual(messages[2].type, "user")
        XCTAssertEqual(messages[2].textContent, "Can you fix the token validation?")

        // 8. Sequential IDs
        XCTAssertEqual(messages[0].id, 0)
        XCTAssertEqual(messages[1].id, 1)
        XCTAssertEqual(messages[2].id, 2)
    }
}
