import Foundation

enum HookSettingsBuilder {

    /// Build the JSON string for Claude's `--settings` parameter.
    static func buildSettingsJSON(hookBinaryPath: String, socketPath: String) -> String {
        // Each hook command: tempest-hook <event_type> <socket_path>
        func cmd(_ eventType: String) -> String {
            "\(hookBinaryPath) \(eventType) \(socketPath)"
        }

        // Each hook type is an array of {matcher, hooks} entries.
        // matcher: empty string matches all events for that hook type.
        // hooks: array of {type, command} objects.
        func entry(_ eventType: String, matcher: String = "") -> [String: Any] {
            ["matcher": matcher, "hooks": [["type": "command", "command": cmd(eventType)]]]
        }

        let hooks: [String: Any] = [
            "hooks": [
                "SessionStart": [entry("session_start")],
                "SessionEnd": [entry("session_end")],
                "UserPromptSubmit": [entry("user_prompt")],
                "PreToolUse": [entry("pre_tool_use")],
                "Stop": [entry("stop")],
                "Notification": [
                    entry("idle_prompt", matcher: "idle_prompt"),
                    entry("permission_prompt", matcher: "permission_prompt")
                ],
                "PermissionRequest": [entry("permission_request")]
            ]
        ]

        let data = try! JSONSerialization.data(withJSONObject: hooks, options: [.prettyPrinted, .sortedKeys])
        // JSONSerialization escapes forward slashes as \/; undo that for readability.
        return String(data: data, encoding: .utf8)!.replacingOccurrences(of: "\\/", with: "/")
    }

    /// Write settings JSON to a temp file. Returns the file path.
    static func writeSettingsFile(hookBinaryPath: String, socketPath: String) -> String {
        let json = buildSettingsJSON(hookBinaryPath: hookBinaryPath, socketPath: socketPath)
        let path = NSTemporaryDirectory() + "tempest-hooks-\(UUID().uuidString).json"
        try! Data(json.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        return path
    }

    /// Delete a previously written settings file.
    static func cleanupSettingsFile(at path: String) {
        try? FileManager.default.removeItem(atPath: path)
    }

    /// Resolve the path to the tempest-hook binary bundled in the app.
    static var hookBinaryPath: String {
        let execURL = Bundle.main.executableURL!
        return execURL.deletingLastPathComponent().appendingPathComponent("tempest-hook").path
    }

    /// Resolve the socket path for this user.
    static var socketPath: String {
        "/tmp/tempest-\(getuid()).sock"
    }
}
