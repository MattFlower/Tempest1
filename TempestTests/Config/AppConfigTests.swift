import XCTest
@testable import Tempest

final class AppConfigTests: XCTestCase {

    let testConfigDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("tempest-test-\(UUID().uuidString)")

    override func setUp() {
        try? FileManager.default.createDirectory(at: testConfigDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: testConfigDir)
    }

    func testDefaultConfig() {
        let config = AppConfig()
        XCTAssertEqual(
            config.workspaceRoot,
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("tempest/workspaces").path
        )
        XCTAssertNil(config.jjPath)
        XCTAssertNil(config.claudePath)
        XCTAssertEqual(config.claudeArgs, ["--dangerously-skip-permissions"])
    }

    func testSaveAndLoad() throws {
        var config = AppConfig()
        config.workspaceRoot = "/tmp/my-workspaces"
        config.claudeArgs = ["--dangerously-skip-permissions"]

        let configFile = testConfigDir.appendingPathComponent("config.json")
        try config.save(to: configFile)

        let loaded = try AppConfig.load(from: configFile)
        XCTAssertEqual(loaded.workspaceRoot, "/tmp/my-workspaces")
        XCTAssertEqual(loaded.claudeArgs, ["--dangerously-skip-permissions"])
    }

    func testLoadMissingFileReturnsDefault() throws {
        let missing = testConfigDir.appendingPathComponent("nonexistent.json")
        let config = try AppConfig.load(from: missing)
        XCTAssertEqual(config.claudeArgs, ["--dangerously-skip-permissions"])
    }

    func testRepoListSaveAndLoad() throws {
        let reposFile = testConfigDir.appendingPathComponent("repos.json")
        let paths = ["/Users/me/code/Tempest", "/Users/me/code/Other"]
        try AppConfig.saveRepoPaths(paths, to: reposFile)
        let loaded = try AppConfig.loadRepoPaths(from: reposFile)
        XCTAssertEqual(loaded, paths)
    }

    func testGhPathRoundTrips() throws {
        var config = AppConfig()
        config.ghPath = "/opt/homebrew/bin/gh"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("test-config-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try config.save(to: url)
        let loaded = try AppConfig.load(from: url)
        XCTAssertEqual(loaded.ghPath, "/opt/homebrew/bin/gh")
    }

    func testGhPathDefaultsToNil() {
        let config = AppConfig()
        XCTAssertNil(config.ghPath)
    }
}
