import XCTest
@testable import Tempest

final class ModelTests: XCTestCase {

    func testWorkspaceStatusIdle() {
        let status = WorkspaceStatus.idle
        XCTAssertFalse(status.isRunning)
        XCTAssertFalse(status.isError)
    }

    func testWorkspaceStatusRunning() {
        let status = WorkspaceStatus.running
        XCTAssertTrue(status.isRunning)
    }

    func testWorkspaceStatusError() {
        let status = WorkspaceStatus.error("directory deleted")
        XCTAssertTrue(status.isError)
    }

    func testWorkspaceCreation() {
        let ws = TempestWorkspace(
            name: "auth-refactor",
            path: URL(fileURLWithPath: "/tmp/workspaces/tempest/auth-refactor"),
            sourceRepo: URL(fileURLWithPath: "/Users/me/code/Tempest")
        )
        XCTAssertEqual(ws.name, "auth-refactor")
        XCTAssertEqual(ws.status, .idle)
        XCTAssertNil(ws.activeSession)
    }

    func testSessionCreation() {
        let session = Session(workspacePath: URL(fileURLWithPath: "/tmp/ws"))
        XCTAssertNil(session.processID)
        XCTAssertNil(session.exitCode)
        XCTAssertNotNil(session.startedAt)
    }

    func testSourceRepoNameDerivedFromPath() {
        let repo = SourceRepo(path: URL(fileURLWithPath: "/Users/me/code/Tempest"))
        XCTAssertEqual(repo.name, "Tempest")
    }

    func testSourceRepoSlug() {
        let repo1 = SourceRepo(path: URL(fileURLWithPath: "/Users/me/code/app"))
        let repo2 = SourceRepo(path: URL(fileURLWithPath: "/Users/me/other/app"))
        XCTAssertNotEqual(repo1.slug, repo2.slug)
        XCTAssertEqual(repo1.slug, "code-app")
        XCTAssertEqual(repo2.slug, "other-app")
    }

    func testTempestErrorDescription() {
        let error = TempestError.notARepository(path: URL(fileURLWithPath: "/tmp/foo"))
        XCTAssertTrue(error.localizedDescription.contains("not a jj or git repository"))
    }
}
