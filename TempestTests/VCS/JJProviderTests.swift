import XCTest
@testable import Tempest

final class JJProviderTests: XCTestCase {

    var testRepoDir: URL!
    var testWorkspaceRoot: URL!

    override func setUp() async throws {
        testRepoDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jj-test-repo-\(UUID().uuidString)")
        testWorkspaceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("jj-test-ws-\(UUID().uuidString)")

        try FileManager.default.createDirectory(at: testRepoDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: testWorkspaceRoot, withIntermediateDirectories: true)

        // Use PathResolver to find jj (handles GUI app PATH issues)
        let resolver = PathResolver()
        let jjPath: String
        do {
            jjPath = try resolver.resolve(binary: "jj", configuredPath: nil)
        } catch {
            throw XCTSkip("jj not available: \(error)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: jjPath)
        process.arguments = ["git", "init"]
        process.currentDirectoryPath = testRepoDir.path
        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let stderr = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw XCTSkip("jj git init failed: \(stderr)")
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: testRepoDir)
        try? FileManager.default.removeItem(at: testWorkspaceRoot)
    }

    func testCreateWorkspace() async throws {
        let provider = JJProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("test-feature")

        let workspace = try await provider.createWorkspace(name: "test-feature", at: wsPath, branch: nil)

        XCTAssertEqual(workspace.name, "test-feature")
        XCTAssertTrue(FileManager.default.fileExists(atPath: wsPath.path))
    }

    func testListWorkspaces() async throws {
        let provider = JJProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("list-test")

        _ = try await provider.createWorkspace(name: "list-test", at: wsPath, branch: nil)
        let names = try await provider.listWorkspaceNames()

        XCTAssertTrue(names.count >= 2)
        XCTAssertTrue(names.contains("list-test"))
    }

    func testArchiveWorkspace() async throws {
        let provider = JJProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("to-archive")

        let workspace = try await provider.createWorkspace(name: "to-archive", at: wsPath, branch: nil)
        try await provider.archiveWorkspace(workspace)

        XCTAssertFalse(FileManager.default.fileExists(atPath: wsPath.path))
    }

    func testDiff() async throws {
        let provider = JJProvider(repoPath: testRepoDir)
        let diff = try await provider.diff(for: TempestWorkspace(
            name: "default",
            path: testRepoDir,
            sourceRepo: testRepoDir
        ))
        XCTAssertNotNil(diff)
    }

    func testStatus() async throws {
        let provider = JJProvider(repoPath: testRepoDir)
        let status = try await provider.status(for: TempestWorkspace(
            name: "default",
            path: testRepoDir,
            sourceRepo: testRepoDir
        ))
        XCTAssertFalse(status.isEmpty)
    }
}
