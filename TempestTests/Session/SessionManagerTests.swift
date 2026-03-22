import XCTest
@testable import Tempest

@MainActor
final class SessionManagerTests: XCTestCase {

    func testBuildCommandNew() {
        var config = AppConfig()
        config.claudeArgs = ["--dangerously-skip-permissions"]
        let sm = SessionManager(config: config)
        let cmd = sm.buildCommandString(claudePath: "/usr/local/bin/claude", resume: false)
        XCTAssertEqual(cmd, "/usr/local/bin/claude --dangerously-skip-permissions")
    }

    func testBuildCommandResume() {
        var config = AppConfig()
        config.claudeArgs = []
        let sm = SessionManager(config: config)
        let cmd = sm.buildCommandString(claudePath: "/usr/local/bin/claude", resume: true)
        XCTAssertEqual(cmd, "/usr/local/bin/claude -c")
    }

    func testBuildCommandResumeWithArgs() {
        var config = AppConfig()
        config.claudeArgs = ["--dangerously-skip-permissions", "--verbose"]
        let sm = SessionManager(config: config)
        let cmd = sm.buildCommandString(claudePath: "/usr/local/bin/claude", resume: true)
        XCTAssertEqual(cmd, "/usr/local/bin/claude -c --dangerously-skip-permissions --verbose")
    }

    func testBuildCommandResumeBySessionID() {
        var config = AppConfig()
        config.claudeArgs = ["--dangerously-skip-permissions"]
        let sm = SessionManager(config: config)
        let cmd = sm.buildCommandString(claudePath: "/usr/local/bin/claude", resumeSessionID: "abc-123")
        XCTAssertEqual(cmd, "/usr/local/bin/claude --resume abc-123 --dangerously-skip-permissions")
    }

    func testBuildCommandResumeBySessionIDNoArgs() {
        var config = AppConfig()
        config.claudeArgs = []
        let sm = SessionManager(config: config)
        let cmd = sm.buildCommandString(claudePath: "/usr/local/bin/claude", resumeSessionID: "abc-123")
        XCTAssertEqual(cmd, "/usr/local/bin/claude --resume abc-123")
    }

    func testCreateShellSessionReturnsState() {
        let config = AppConfig()
        let sm = SessionManager(config: config)
        let state = sm.createShellSession(in: URL(fileURLWithPath: "/tmp/test"))
        XCTAssertNotNil(state)
    }
}
