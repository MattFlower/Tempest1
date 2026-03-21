import XCTest
@testable import Tempest

@MainActor
final class WorkspaceManagerTests: XCTestCase {

    var testDir: URL!

    override func setUp() async throws {
        testDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wm-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)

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
        process.currentDirectoryPath = testDir.path
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw XCTSkip("jj git init failed")
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: testDir)
    }

    func testAddRepo() async throws {
        let manager = WorkspaceManager()
        try await manager.addRepo(at: testDir)
        XCTAssertEqual(manager.repos.count, 1)
        XCTAssertEqual(manager.repos.first?.name, testDir.lastPathComponent)
    }

    func testAddRepoFailsForNonRepo() async {
        let manager = WorkspaceManager()
        let emptyDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wm-empty-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: emptyDir) }

        do {
            try await manager.addRepo(at: emptyDir)
            XCTFail("Should have thrown")
        } catch {
            XCTAssertTrue(error is TempestError)
        }
    }

    func testRemoveRepo() async throws {
        let manager = WorkspaceManager()
        try await manager.addRepo(at: testDir)
        XCTAssertEqual(manager.repos.count, 1)

        manager.removeRepo(manager.repos[0])
        XCTAssertEqual(manager.repos.count, 0)
    }
}
