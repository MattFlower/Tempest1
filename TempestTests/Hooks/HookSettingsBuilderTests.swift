import XCTest
@testable import Tempest

final class HookSettingsBuilderTests: XCTestCase {

    func testGeneratesValidJSON() throws {
        let json = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/Applications/Tempest.app/Contents/MacOS/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        let data = Data(json.utf8)
        let parsed = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let hooks = parsed["hooks"] as! [String: Any]

        XCTAssertNotNil(hooks["SessionStart"])
        XCTAssertNotNil(hooks["SessionEnd"])
        XCTAssertNotNil(hooks["UserPromptSubmit"])
        XCTAssertNotNil(hooks["PreToolUse"])
        XCTAssertNotNil(hooks["Stop"])
        XCTAssertNotNil(hooks["Notification"])
        XCTAssertNotNil(hooks["PermissionRequest"])
    }

    func testHookCommandContainsBinaryPath() throws {
        let json = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/path/to/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        XCTAssertTrue(json.contains("/path/to/tempest-hook"))
    }

    func testHookCommandContainsSocketPath() throws {
        let json = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/path/to/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        XCTAssertTrue(json.contains("/tmp/tempest-501.sock"))
    }

    func testNotificationHooksHaveMatchers() throws {
        let json = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/path/to/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        let data = Data(json.utf8)
        let parsed = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let hooks = parsed["hooks"] as! [String: Any]
        let notifications = hooks["Notification"] as! [[String: Any]]

        XCTAssertEqual(notifications.count, 2)
        let matchers = notifications.compactMap { $0["matcher"] as? String }
        XCTAssertTrue(matchers.contains("idle_prompt"))
        XCTAssertTrue(matchers.contains("permission_prompt"))
    }

    func testHookEntriesHaveCorrectStructure() throws {
        let json = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/path/to/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        let data = Data(json.utf8)
        let parsed = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let hooks = parsed["hooks"] as! [String: Any]
        let sessionStart = hooks["SessionStart"] as! [[String: Any]]

        // Each entry must have "matcher" and "hooks" keys
        XCTAssertEqual(sessionStart.count, 1)
        let entry = sessionStart[0]
        XCTAssertNotNil(entry["matcher"])
        let innerHooks = entry["hooks"] as! [[String: Any]]
        XCTAssertEqual(innerHooks.count, 1)
        XCTAssertEqual(innerHooks[0]["type"] as? String, "command")
        XCTAssertTrue((innerHooks[0]["command"] as? String)?.contains("session_start") ?? false)
    }

    func testWriteAndCleanupSettingsFile() throws {
        let path = HookSettingsBuilder.writeSettingsFile(
            hookBinaryPath: "/path/to/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        // Verify it's valid JSON
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: data))

        // Cleanup
        HookSettingsBuilder.cleanupSettingsFile(at: path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }
}
