import XCTest
@testable import Tempest

final class RipgrepSearcherTests: XCTestCase {

    var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-rg-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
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

    private func makeSearcher() -> RipgrepSearcher {
        RipgrepSearcher(claudeDir: tempDir)
    }

    // MARK: - Tests

    func testSearchFindsMatchingFiles() async throws {
        let searcher = makeSearcher()
        try XCTSkipUnless(searcher.isAvailable, "rg not found")

        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Fix the authentication bug"},"uuid":"u1","sessionId":"sess-1"}
        """)
        try writeSessionFile(in: projectDir, sessionId: "sess-2", content: """
        {"type":"user","message":{"role":"user","content":"Hello world"},"uuid":"u2","sessionId":"sess-2"}
        """)

        let results = await searcher.search(query: "authentication", scope: .allProjects)
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results[0].hasSuffix("sess-1.jsonl"))
    }

    func testSearchIsCaseInsensitive() async throws {
        let searcher = makeSearcher()
        try XCTSkipUnless(searcher.isAvailable, "rg not found")

        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"Fix the Authentication Bug"},"uuid":"u1","sessionId":"sess-1"}
        """)

        let results = await searcher.search(query: "authentication", scope: .allProjects)
        XCTAssertEqual(results.count, 1)
    }

    func testSearchScopedToProject() async throws {
        let searcher = makeSearcher()
        try XCTSkipUnless(searcher.isAvailable, "rg not found")

        let proj1 = try createProjectDir("-Users-test-proj1")
        let proj2 = try createProjectDir("-Users-test-proj2")
        try writeSessionFile(in: proj1, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"hello world"},"uuid":"u1","sessionId":"sess-1"}
        """)
        try writeSessionFile(in: proj2, sessionId: "sess-2", content: """
        {"type":"user","message":{"role":"user","content":"hello world"},"uuid":"u2","sessionId":"sess-2"}
        """)

        let scopedResults = await searcher.search(query: "hello", scope: .project(path: "-Users-test-proj1"))
        XCTAssertEqual(scopedResults.count, 1)
        XCTAssertTrue(scopedResults[0].contains("-Users-test-proj1"))
    }

    func testSearchAllProjects() async throws {
        let searcher = makeSearcher()
        try XCTSkipUnless(searcher.isAvailable, "rg not found")

        let proj1 = try createProjectDir("-Users-test-proj1")
        let proj2 = try createProjectDir("-Users-test-proj2")
        try writeSessionFile(in: proj1, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"hello world"},"uuid":"u1","sessionId":"sess-1"}
        """)
        try writeSessionFile(in: proj2, sessionId: "sess-2", content: """
        {"type":"user","message":{"role":"user","content":"hello world"},"uuid":"u2","sessionId":"sess-2"}
        """)

        let results = await searcher.search(query: "hello", scope: .allProjects)
        XCTAssertEqual(results.count, 2)
    }

    func testSearchReturnsEmptyForNoMatches() async throws {
        let searcher = makeSearcher()
        try XCTSkipUnless(searcher.isAvailable, "rg not found")

        let projectDir = try createProjectDir("-Users-test")
        try writeSessionFile(in: projectDir, sessionId: "sess-1", content: """
        {"type":"user","message":{"role":"user","content":"hello world"},"uuid":"u1","sessionId":"sess-1"}
        """)

        let results = await searcher.search(query: "nonexistent_term_xyz", scope: .allProjects)
        XCTAssertTrue(results.isEmpty)
    }

    func testRipgrepNotFound() async {
        let searcher = RipgrepSearcher(rgPath: nil, claudeDir: tempDir)
        XCTAssertFalse(searcher.isAvailable)

        let results = await searcher.search(query: "test", scope: .allProjects)
        XCTAssertTrue(results.isEmpty)
    }
}
