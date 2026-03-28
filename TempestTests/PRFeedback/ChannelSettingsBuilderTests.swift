import XCTest
@testable import Tempest

final class ChannelSettingsBuilderTests: XCTestCase {
    func testBuildSettingsJSON() throws {
        let json = ChannelSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/path/to/hook",
            socketPath: "/tmp/test.sock",
            channelServerPath: "/path/to/channel.ts",
            channelSocketPath: "/path/to/pr-channel.sock",
            workspaceName: "my-workspace"
        )
        // Should contain hook config
        XCTAssertTrue(json.contains("hooks"))
        // Should contain MCP server config
        XCTAssertTrue(json.contains("mcpServers"))
        XCTAssertTrue(json.contains("tempest-pr"))
        XCTAssertTrue(json.contains("my-workspace"))
        XCTAssertTrue(json.contains("channel.ts"))
    }

    func testChannelServerPath() {
        let path = ChannelSettingsBuilder.channelServerPath
        XCTAssertTrue(path.hasSuffix("TempestChannel/channel.ts"))
    }
}
