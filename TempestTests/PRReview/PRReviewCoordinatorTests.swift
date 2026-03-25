import XCTest
@testable import Tempest

@MainActor
final class PRReviewCoordinatorTests: XCTestCase {

    func testParseGitHubRemoteHTTPS() {
        let remote = "https://github.com/owner/repo.git"
        let result = PRReviewCoordinator.parseGitHubRemote(remote)
        XCTAssertEqual(result, "owner/repo")
    }

    func testParseGitHubRemoteHTTPSNoGit() {
        let remote = "https://github.com/owner/repo"
        let result = PRReviewCoordinator.parseGitHubRemote(remote)
        XCTAssertEqual(result, "owner/repo")
    }

    func testParseGitHubRemoteSSH() {
        let remote = "git@github.com:owner/repo.git"
        let result = PRReviewCoordinator.parseGitHubRemote(remote)
        XCTAssertEqual(result, "owner/repo")
    }

    func testParseGitHubRemoteSSHNoGit() {
        let remote = "git@github.com:owner/repo"
        let result = PRReviewCoordinator.parseGitHubRemote(remote)
        XCTAssertEqual(result, "owner/repo")
    }

    func testParseGitHubRemoteInvalid() {
        let remote = "https://gitlab.com/owner/repo"
        let result = PRReviewCoordinator.parseGitHubRemote(remote)
        XCTAssertNil(result)
    }

    func testFindExistingWorkspace() {
        let workspaces = [
            TempestWorkspace(name: "default", path: URL(fileURLWithPath: "/tmp/a"), sourceRepo: URL(fileURLWithPath: "/tmp")),
            TempestWorkspace(name: "pr-42-fix-bug", path: URL(fileURLWithPath: "/tmp/b"), sourceRepo: URL(fileURLWithPath: "/tmp")),
            TempestWorkspace(name: "feature-x", path: URL(fileURLWithPath: "/tmp/c"), sourceRepo: URL(fileURLWithPath: "/tmp")),
        ]
        let found = PRReviewCoordinator.findExistingPRWorkspace(number: 42, in: workspaces)
        XCTAssertEqual(found?.name, "pr-42-fix-bug")
    }

    func testFindExistingWorkspaceNotFound() {
        let workspaces = [
            TempestWorkspace(name: "default", path: URL(fileURLWithPath: "/tmp/a"), sourceRepo: URL(fileURLWithPath: "/tmp")),
        ]
        let found = PRReviewCoordinator.findExistingPRWorkspace(number: 42, in: workspaces)
        XCTAssertNil(found)
    }
}
