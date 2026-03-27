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

    func testBuildCommandWithSettingsPath() {
        var config = AppConfig()
        config.claudeArgs = ["--dangerously-skip-permissions"]
        let sm = SessionManager(config: config)
        let cmd = sm.buildCommandString(
            claudePath: "/usr/local/bin/claude",
            resume: false,
            settingsPath: "/tmp/tempest-hooks-abc.json"
        )
        XCTAssertEqual(cmd, "/usr/local/bin/claude --settings /tmp/tempest-hooks-abc.json --dangerously-skip-permissions")
    }

    func testBuildCommandResumeWithSettingsPath() {
        var config = AppConfig()
        config.claudeArgs = []
        let sm = SessionManager(config: config)
        let cmd = sm.buildCommandString(
            claudePath: "/usr/local/bin/claude",
            resume: true,
            settingsPath: "/tmp/tempest-hooks-abc.json"
        )
        XCTAssertEqual(cmd, "/usr/local/bin/claude -c --settings /tmp/tempest-hooks-abc.json")
    }

    func testBuildCommandResumeByIDWithSettingsPath() {
        var config = AppConfig()
        config.claudeArgs = ["--dangerously-skip-permissions"]
        let sm = SessionManager(config: config)
        let cmd = sm.buildCommandString(
            claudePath: "/usr/local/bin/claude",
            resumeSessionID: "abc-123",
            settingsPath: "/tmp/tempest-hooks-abc.json"
        )
        XCTAssertEqual(cmd, "/usr/local/bin/claude --resume abc-123 --settings /tmp/tempest-hooks-abc.json --dangerously-skip-permissions")
    }

    func testBuildCommandWithoutSettingsPath() {
        var config = AppConfig()
        config.claudeArgs = ["--dangerously-skip-permissions"]
        let sm = SessionManager(config: config)
        let cmd = sm.buildCommandString(
            claudePath: "/usr/local/bin/claude",
            resume: false,
            settingsPath: nil
        )
        XCTAssertEqual(cmd, "/usr/local/bin/claude --dangerously-skip-permissions")
    }

    func testBuildEditorCommand() {
        let config = AppConfig()
        let sm = SessionManager(config: config)
        let cmd = sm.buildEditorCommand(filePath: "/Users/test/repo/main.swift")
        XCTAssertEqual(cmd, "nvim '/Users/test/repo/main.swift'")
    }

    func testBuildEditorCommandEscapesSingleQuotes() {
        let config = AppConfig()
        let sm = SessionManager(config: config)
        let cmd = sm.buildEditorCommand(filePath: "/Users/test/it's a file.swift")
        XCTAssertEqual(cmd, "nvim '/Users/test/it'\\''s a file.swift'")
    }

    func testBuildEditorCommandWithLineNumber() {
        let config = AppConfig()
        let sm = SessionManager(config: config)
        let cmd = sm.buildEditorCommand(filePath: "/Users/test/repo/main.swift", line: 42)
        XCTAssertEqual(cmd, "nvim +42 '/Users/test/repo/main.swift'")
    }

    func testBuildEditorCommandWithNilLineNumber() {
        let config = AppConfig()
        let sm = SessionManager(config: config)
        let cmd = sm.buildEditorCommand(filePath: "/Users/test/repo/main.swift", line: nil)
        XCTAssertEqual(cmd, "nvim '/Users/test/repo/main.swift'")
    }
}
