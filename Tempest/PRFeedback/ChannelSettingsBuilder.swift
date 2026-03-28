import Foundation

enum ChannelSettingsBuilder {

    /// Build settings JSON that includes both hooks AND the channel MCP server.
    static func buildSettingsJSON(
        hookBinaryPath: String,
        socketPath: String,
        channelServerPath: String,
        channelSocketPath: String,
        workspaceName: String
    ) -> String {
        // Start with the standard hook settings
        let hookSettings = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: hookBinaryPath,
            socketPath: socketPath
        )

        // Parse to add MCP server config
        guard var dict = try? JSONSerialization.jsonObject(with: Data(hookSettings.utf8)) as? [String: Any] else {
            return hookSettings
        }

        // Add MCP server for channel
        dict["mcpServers"] = [
            "tempest-pr": [
                "command": "bun",
                "args": [channelServerPath],
                "env": [
                    "TEMPEST_SOCKET_PATH": channelSocketPath,
                    "TEMPEST_WORKSPACE": workspaceName
                ]
            ]
        ]

        let data = try! JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
        return String(data: data, encoding: .utf8)!.replacingOccurrences(of: "\\/", with: "/")
    }

    /// Write settings file. Returns path.
    static func writeSettingsFile(
        hookBinaryPath: String,
        socketPath: String,
        channelSocketPath: String,
        workspaceName: String
    ) -> String {
        let json = buildSettingsJSON(
            hookBinaryPath: hookBinaryPath,
            socketPath: socketPath,
            channelServerPath: channelServerPath,
            channelSocketPath: channelSocketPath,
            workspaceName: workspaceName
        )
        let path = NSTemporaryDirectory() + "tempest-channel-\(UUID().uuidString).json"
        try! Data(json.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        return path
    }

    /// Path to bundled channel.ts
    static var channelServerPath: String {
        Bundle.main.resourceURL!
            .appendingPathComponent("TempestChannel")
            .appendingPathComponent("channel.ts")
            .path
    }

    /// Socket path for the HTTP-over-socket server
    static var channelSocketPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.tempest/pr-channel.sock"
    }
}
