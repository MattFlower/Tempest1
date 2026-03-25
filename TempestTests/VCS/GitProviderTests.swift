import XCTest
@testable import Tempest

final class GitProviderTests: XCTestCase {

    var testRepoDir: URL!
    var testWorkspaceRoot: URL!

    override func setUp() async throws {
        testRepoDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("git-test-repo-\(UUID().uuidString)")
        testWorkspaceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("git-test-ws-\(UUID().uuidString)")

        try FileManager.default.createDirectory(at: testRepoDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: testWorkspaceRoot, withIntermediateDirectories: true)

        // Use PathResolver to find git
        let resolver = PathResolver()
        let gitPath: String
        do {
            gitPath = try resolver.resolve(binary: "git", configuredPath: nil)
        } catch {
            throw XCTSkip("git not available: \(error)")
        }

        // git init
        try runProcess(gitPath, args: ["init"], in: testRepoDir)
        // Configure user for commits
        try runProcess(gitPath, args: ["config", "user.email", "test@test.com"], in: testRepoDir)
        try runProcess(gitPath, args: ["config", "user.name", "Test"], in: testRepoDir)
        // Create initial commit (git worktrees require at least one commit)
        let readmePath = testRepoDir.appendingPathComponent("README.md")
        try "# Test".write(to: readmePath, atomically: true, encoding: .utf8)
        try runProcess(gitPath, args: ["add", "."], in: testRepoDir)
        try runProcess(gitPath, args: ["commit", "-m", "Initial commit"], in: testRepoDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: testRepoDir)
        try? FileManager.default.removeItem(at: testWorkspaceRoot)
    }

    func testCreateWorkspace() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("test-feature")

        let workspace = try await provider.createWorkspace(name: "test-feature", at: wsPath, branch: "test-feature")

        XCTAssertEqual(workspace.name, "test-feature")
        XCTAssertTrue(FileManager.default.fileExists(atPath: wsPath.path))
    }

    func testCreateWorkspaceBranchDefaultsToName() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("my-branch")

        _ = try await provider.createWorkspace(name: "my-branch", at: wsPath, branch: nil)

        // Verify the worktree was created with branch "my-branch"
        XCTAssertTrue(FileManager.default.fileExists(atPath: wsPath.path))
    }

    func testListWorkspaceNames() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("list-test")

        _ = try await provider.createWorkspace(name: "list-test", at: wsPath, branch: "list-test")
        let names = try await provider.listWorkspaceNames()

        XCTAssertTrue(names.count >= 2)
        XCTAssertTrue(names.contains("default"))
        XCTAssertTrue(names.contains("list-test"))
    }

    func testListWorkspaceNamesMainIsDefault() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let names = try await provider.listWorkspaceNames()

        XCTAssertEqual(names.first, "default")
    }

    func testArchiveWorkspace() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("to-archive")

        let workspace = try await provider.createWorkspace(name: "to-archive", at: wsPath, branch: "to-archive")
        try await provider.archiveWorkspace(workspace)

        XCTAssertFalse(FileManager.default.fileExists(atPath: wsPath.path))
    }

    func testArchiveMainWorktreeThrows() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let mainWorkspace = TempestWorkspace(
            name: "default",
            path: testRepoDir,
            sourceRepo: testRepoDir
        )

        do {
            try await provider.archiveWorkspace(mainWorkspace)
            XCTFail("Expected cannotArchiveMainWorktree error")
        } catch let error as TempestError {
            if case .cannotArchiveMainWorktree = error {
                // Expected
            } else {
                XCTFail("Wrong error: \(error)")
            }
        }
    }

    func testDiff() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let diff = try await provider.diff(for: TempestWorkspace(
            name: "default",
            path: testRepoDir,
            sourceRepo: testRepoDir
        ))
        XCTAssertNotNil(diff)
    }

    func testStatus() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let status = try await provider.status(for: TempestWorkspace(
            name: "default",
            path: testRepoDir,
            sourceRepo: testRepoDir
        ))
        XCTAssertFalse(status.isEmpty)
    }

    func testCreateWorkspaceOnExistingBranch() async throws {
        let provider = GitProvider(repoPath: testRepoDir)

        // Create a branch in the test repo
        let resolver = PathResolver()
        let gitPath = try resolver.resolve(binary: "git", configuredPath: nil)
        try runProcess(gitPath, args: ["branch", "existing-feature"], in: testRepoDir)

        let wsPath = testWorkspaceRoot.appendingPathComponent("existing-feature")
        let workspace = try await provider.createWorkspace(
            name: "existing-feature", at: wsPath, branch: "existing-feature", useExistingBranch: true
        )

        XCTAssertEqual(workspace.name, "existing-feature")
        XCTAssertTrue(FileManager.default.fileExists(atPath: wsPath.path))
    }

    func testParseWorktreeListSingleWorktree() {
        let provider = GitProvider(repoPath: testRepoDir)
        let output = """
        worktree /path/to/repo
        HEAD abc123
        branch refs/heads/main

        """
        let names = provider.parseWorktreeList(output)
        XCTAssertEqual(names, ["default"])
    }

    func testParseWorktreeListMultipleWorktrees() {
        let provider = GitProvider(repoPath: testRepoDir)
        let output = """
        worktree /path/to/repo
        HEAD abc123
        branch refs/heads/main

        worktree /path/to/feature-x
        HEAD def456
        branch refs/heads/feature-x

        """
        let names = provider.parseWorktreeList(output)
        XCTAssertEqual(names, ["default", "feature-x"])
    }

    func testParseWorktreeListDetachedHead() {
        let provider = GitProvider(repoPath: testRepoDir)
        let output = """
        worktree /path/to/repo
        HEAD abc123
        branch refs/heads/main

        worktree /path/to/detached-wt
        HEAD def456
        detached

        """
        let names = provider.parseWorktreeList(output)
        XCTAssertEqual(names, ["default", "detached-wt"])
    }

    // MARK: - Helpers

    private func runProcess(_ executable: String, args: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.currentDirectoryPath = directory.path
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let stderr = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(domain: "GitProviderTests", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: stderr])
        }
    }
}
