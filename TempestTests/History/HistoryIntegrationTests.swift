import XCTest
@testable import Tempest

final class HistoryIntegrationTests: XCTestCase {

    var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-integration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testFullPipeline_ImportSearchRetrieve() throws {
        // 1. Create fake Claude project structure
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test-myapp")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        // Write sessions-index.json
        let indexContent = """
        {"version":1,"entries":[{"sessionId":"sess-1","fullPath":"\(projectDir.path)/sess-1.jsonl","summary":"Fix authentication","messageCount":3,"created":"2026-03-22T10:00:00Z","modified":"2026-03-22T11:00:00Z","gitBranch":"main"}],"originalPath":"/Users/test/myapp"}
        """
        try indexContent.write(to: projectDir.appendingPathComponent("sessions-index.json"), atomically: true, encoding: .utf8)

        // Write session JSONL
        let sessionContent = """
        {"type":"user","message":{"role":"user","content":"Fix the authentication middleware"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"I'll look at the auth code."},{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"src/auth.ts"}}]},"uuid":"u2","timestamp":"2026-03-22T10:00:01Z","sessionId":"sess-1"}
        {"type":"user","message":{"role":"user","content":"Can you fix the token validation?"},"uuid":"u3","timestamp":"2026-03-22T10:00:02Z","sessionId":"sess-1"}
        """
        try sessionContent.write(to: projectDir.appendingPathComponent("sess-1.jsonl"), atomically: true, encoding: .utf8)

        // 2. Import
        let db = try HistoryDatabase(path: ":memory:")
        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()

        // 3. Verify sessions
        let sessions = try db.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].summary, "Fix authentication")

        // 4. Search
        let searchResults = try db.searchSessions(query: "authentication", scope: .allProjects)
        XCTAssertEqual(searchResults.count, 1)

        let tokenResults = try db.searchSessions(query: "token validation", scope: .allProjects)
        XCTAssertEqual(tokenResults.count, 1)

        let noResults = try db.searchSessions(query: "nonexistent_term_xyz", scope: .allProjects)
        XCTAssertTrue(noResults.isEmpty)

        // 5. Retrieve messages
        let messages = try db.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 3)
        XCTAssertEqual(messages[0].type, "user")
        XCTAssertEqual(messages[1].type, "assistant")
        XCTAssertEqual(messages[1].toolCalls.count, 1)
        XCTAssertEqual(messages[1].toolCalls[0].name, "Read")

        // 6. Scope filtering
        let proj = try db.sessions(for: .allProjects)
        let projectId = proj[0].projectId
        let scopedResults = try db.searchSessions(query: "authentication", scope: .project(id: projectId))
        XCTAssertEqual(scopedResults.count, 1)
    }
}
