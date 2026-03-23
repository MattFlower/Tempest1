import XCTest
@testable import Tempest

final class HistoryMetadataCacheTests: XCTestCase {

    var tempDir: URL!
    var cacheFileURL: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-cache-test-\(UUID().uuidString)")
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

    // MARK: - Tests

    func testScanFindsSessionFiles() throws {
        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Fix the auth bug"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        """)

        let cache = HistoryMetadataCache(claudeDir: tempDir, cacheFileURL: cacheFileURL)
        cache.scan()

        let sessions = cache.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].id, "sess-1")
        XCTAssertEqual(sessions[0].firstPrompt, "Fix the auth bug")
        XCTAssertEqual(sessions[0].projectPath, "-Users-test")
    }

    func testScanExtractsGitBranch() throws {
        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"feature/auth"}
        """)

        let cache = HistoryMetadataCache(claudeDir: tempDir, cacheFileURL: cacheFileURL)
        cache.scan()

        let sessions = cache.sessions(for: .allProjects)
        XCTAssertEqual(sessions[0].gitBranch, "feature/auth")
    }

    func testScanSkipsSessionsIndexJson() throws {
        let projectDir = try createProjectDir("-Users-test")
        // Write a sessions-index.json (should be skipped)
        let indexFile = projectDir.appendingPathComponent("sessions-index.json")
        try "{}".write(to: indexFile, atomically: true, encoding: .utf8)
        // Write actual session
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","sessionId":"sess-1"}
        """)

        let cache = HistoryMetadataCache(claudeDir: tempDir, cacheFileURL: cacheFileURL)
        cache.scan()

        let sessions = cache.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].id, "sess-1")
    }

    func testRescanSkipsUnchangedFiles() throws {
        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","sessionId":"sess-1"}
        """)

        let cache = HistoryMetadataCache(claudeDir: tempDir, cacheFileURL: cacheFileURL)
        cache.scan()

        let sessions1 = cache.sessions(for: .allProjects)
        XCTAssertEqual(sessions1.count, 1)

        // Scan again without changes — should still work and not duplicate
        cache.scan()
        let sessions2 = cache.sessions(for: .allProjects)
        XCTAssertEqual(sessions2.count, 1)
    }

    func testSessionsScopedToProject() throws {
        let proj1 = try createProjectDir("-Users-test-proj1")
        let proj2 = try createProjectDir("-Users-test-proj2")
        try writeSessionFile(in: proj1, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Hello proj1"},"uuid":"u1","sessionId":"sess-1"}
        """)
        try writeSessionFile(in: proj2, sessionId: "sess-2", content: """
        {"type":"user","message":{"role":"user","content":"Hello proj2"},"uuid":"u2","sessionId":"sess-2"}
        """)

        let cache = HistoryMetadataCache(claudeDir: tempDir, cacheFileURL: cacheFileURL)
        cache.scan()

        let allSessions = cache.sessions(for: .allProjects)
        XCTAssertEqual(allSessions.count, 2)

        let proj1Sessions = cache.sessions(for: .project(path: "-Users-test-proj1"))
        XCTAssertEqual(proj1Sessions.count, 1)
        XCTAssertEqual(proj1Sessions[0].id, "sess-1")

        let proj2Sessions = cache.sessions(for: .project(path: "-Users-test-proj2"))
        XCTAssertEqual(proj2Sessions.count, 1)
        XCTAssertEqual(proj2Sessions[0].id, "sess-2")
    }

    func testCachePersistsToDisk() throws {
        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","sessionId":"sess-1"}
        """)

        let cache1 = HistoryMetadataCache(claudeDir: tempDir, cacheFileURL: cacheFileURL)
        cache1.scan()
        cache1.save()

        // Verify cache file exists
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFileURL.path))

        // Load into a new cache instance
        let cache2 = HistoryMetadataCache(claudeDir: tempDir, cacheFileURL: cacheFileURL)
        cache2.load()

        let sessions = cache2.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].id, "sess-1")
    }

    func testLookupSessionById() throws {
        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","sessionId":"sess-1"}
        """)

        let cache = HistoryMetadataCache(claudeDir: tempDir, cacheFileURL: cacheFileURL)
        cache.scan()

        let path = cache.filePath(forSessionId: "sess-1")
        XCTAssertNotNil(path)
        XCTAssertTrue(path!.path.hasSuffix("sess-1.jsonl"))

        let noPath = cache.filePath(forSessionId: "nonexistent")
        XCTAssertNil(noPath)
    }
}
