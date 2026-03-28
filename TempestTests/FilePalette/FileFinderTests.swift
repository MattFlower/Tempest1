import XCTest
@testable import Tempest

final class FileFinderTests: XCTestCase {

    func testFallbackFindsAllFiles() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try "# README".write(to: tempDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let subDir = tempDir.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try "# Guide".write(to: subDir.appendingPathComponent("guide.md"), atomically: true, encoding: .utf8)
        try "code".write(to: tempDir.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)

        let finder = FileFinder(workspacePath: tempDir)
        let files = await finder.findFiles()

        XCTAssertEqual(files.count, 3)
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("README.md") }))
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("guide.md") }))
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("main.swift") }))
    }

    func testFallbackExcludesNodeModules() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try "# README".write(to: tempDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let nodeModules = tempDir.appendingPathComponent("node_modules/pkg")
        try FileManager.default.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        try "# Package".write(to: nodeModules.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        let finder = FileFinder(workspacePath: tempDir)
        let files = await finder.findFiles()

        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(files[0].hasSuffix("README.md"))
        XCTAssertFalse(files[0].contains("node_modules"))
    }

    func testFilterMatchesFilename() {
        let files = ["/repo/README.md", "/repo/docs/guide.md", "/repo/main.swift"]
        let filtered = FileFinder.filter(files: files, query: "guide")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertTrue(filtered[0].hasSuffix("guide.md"))
    }

    func testFilterByExtension() {
        let files = ["/repo/README.md", "/repo/docs/guide.md", "/repo/main.swift"]
        let filtered = FileFinder.filter(files: files, query: ".md")
        XCTAssertEqual(filtered.count, 2)
    }

    func testFilterEmptyQueryReturnsAll() {
        let files = ["/repo/README.md", "/repo/main.swift"]
        let filtered = FileFinder.filter(files: files, query: "")
        XCTAssertEqual(filtered.count, 2)
    }

    func testFilterIgnoresWorkspacePathPrefix() {
        let files = [
            "/workspaces/pr-feedback/README.md",
            "/workspaces/pr-feedback/main.swift",
            "/workspaces/pr-feedback/docs/pr-feedback-loop.md",
        ]
        let filtered = FileFinder.filter(files: files, query: "pr-feedback", workspacePath: "/workspaces/pr-feedback")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertTrue(filtered[0].hasSuffix("pr-feedback-loop.md"))
    }
}
