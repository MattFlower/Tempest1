import XCTest
@testable import Tempest

final class MarkdownFileFinderTests: XCTestCase {

    func testFallbackFindsMarkdownFiles() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Create some .md files
        try "# README".write(to: tempDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let subDir = tempDir.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try "# Guide".write(to: subDir.appendingPathComponent("guide.md"), atomically: true, encoding: .utf8)

        // Create a non-md file (should be excluded)
        try "code".write(to: tempDir.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)

        let finder = MarkdownFileFinder(workspacePath: tempDir)
        let files = await finder.findMarkdownFiles()

        XCTAssertEqual(files.count, 2)
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("README.md") }))
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("guide.md") }))
    }

    func testFallbackExcludesNodeModules() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try "# README".write(to: tempDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let nodeModules = tempDir.appendingPathComponent("node_modules/pkg")
        try FileManager.default.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        try "# Package".write(to: nodeModules.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        let finder = MarkdownFileFinder(workspacePath: tempDir)
        let files = await finder.findMarkdownFiles()

        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(files[0].hasSuffix("README.md"))
        XCTAssertFalse(files[0].contains("node_modules"))
    }

    func testFilterMatchesFilename() {
        let files = ["/repo/README.md", "/repo/docs/guide.md", "/repo/CHANGELOG.md"]
        let filtered = MarkdownFileFinder.filter(files: files, query: "guide")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertTrue(filtered[0].hasSuffix("guide.md"))
    }

    func testFilterMatchesPath() {
        let files = ["/repo/README.md", "/repo/docs/guide.md", "/repo/CHANGELOG.md"]
        let filtered = MarkdownFileFinder.filter(files: files, query: "docs")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertTrue(filtered[0].hasSuffix("guide.md"))
    }

    func testFilterEmptyQueryReturnsAll() {
        let files = ["/repo/README.md", "/repo/docs/guide.md"]
        let filtered = MarkdownFileFinder.filter(files: files, query: "")
        XCTAssertEqual(filtered.count, 2)
    }
}
