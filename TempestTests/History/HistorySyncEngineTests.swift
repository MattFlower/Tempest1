import XCTest
@testable import Tempest

final class HistorySyncEngineTests: XCTestCase {

    var tempDir: URL!
    var db: HistoryDatabase!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-sync-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        db = try HistoryDatabase(path: ":memory:")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
        db = nil
    }

    func testInitialImportNewSession() throws {
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let sessionFile = projectDir.appendingPathComponent("sess-1.jsonl")
        let line = """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        """
        try line.write(to: sessionFile, atomically: true, encoding: .utf8)

        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()

        let sessions = try db.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].id, "sess-1")

        let messages = try db.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].textContent, "Hello")
    }

    func testIncrementalAppend() throws {
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let sessionFile = projectDir.appendingPathComponent("sess-1.jsonl")
        let line1 = """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}\n
        """
        try line1.write(to: sessionFile, atomically: true, encoding: .utf8)

        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()
        XCTAssertEqual(try db.messages(forSession: "sess-1").count, 1)

        // Append a second message
        let line2 = """
        {"type":"user","message":{"role":"user","content":"World"},"uuid":"u2","timestamp":"2026-03-22T10:00:01Z","sessionId":"sess-1","gitBranch":"main"}\n
        """
        let handle = try FileHandle(forWritingTo: sessionFile)
        handle.seekToEndOfFile()
        handle.write(line2.data(using: .utf8)!)
        handle.closeFile()

        try engine.reconcile()
        XCTAssertEqual(try db.messages(forSession: "sess-1").count, 2)
    }

    func testDeletedSessionHandling() throws {
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let sessionFile = projectDir.appendingPathComponent("sess-1.jsonl")
        try """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","sessionId":"sess-1"}
        """.write(to: sessionFile, atomically: true, encoding: .utf8)

        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()
        XCTAssertEqual(try db.sessions(for: .allProjects).count, 1)

        try FileManager.default.removeItem(at: sessionFile)
        try engine.reconcile()

        XCTAssertEqual(try db.sessions(for: .allProjects).count, 0)
    }

    func testTruncatedFileReimport() throws {
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let sessionFile = projectDir.appendingPathComponent("sess-1.jsonl")
        let longContent = """
        {"type":"user","message":{"role":"user","content":"First"},"uuid":"u1","sessionId":"sess-1"}
        {"type":"user","message":{"role":"user","content":"Second"},"uuid":"u2","sessionId":"sess-1"}\n
        """
        try longContent.write(to: sessionFile, atomically: true, encoding: .utf8)

        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()
        XCTAssertEqual(try db.messages(forSession: "sess-1").count, 2)

        // Truncate to shorter content
        try """
        {"type":"user","message":{"role":"user","content":"Only"},"uuid":"u3","sessionId":"sess-1"}
        """.write(to: sessionFile, atomically: true, encoding: .utf8)

        try engine.reconcile()
        let messages = try db.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].textContent, "Only")
    }
}
