import Foundation

/// A Claude Code session summary for the history viewer.
/// Distinct from the existing `Session` model which represents running terminal sessions.
struct SessionSummary: Identifiable, Sendable {
    let id: String  // Claude Code session UUID
    let projectId: Int
    let summary: String?
    let firstPrompt: String?
    let messageCount: Int?
    let createdAt: String?
    let modifiedAt: String?
    let gitBranch: String?

    var displayTitle: String {
        let raw = summary ?? firstPrompt ?? "Untitled Session"
        return Self.stripTags(raw)
    }

    /// Remove XML/HTML tags from a string
    private static func stripTags(_ string: String) -> String {
        string.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A single message from a Claude Code session.
struct SessionMessage: Identifiable, Sendable {
    let id: Int  // SQLite rowid
    let sessionId: String
    let uuid: String?
    let type: String  // "user", "assistant", "system"
    let timestamp: String?
    let messageIndex: Int
    let textContent: String?
    let toolCalls: [ToolCallInfo]
    let searchableText: String?
}

/// Summary of a single tool call within an assistant message.
struct ToolCallInfo: Sendable, Codable {
    let name: String
    let inputSummary: String
    let fullInput: String?
    let output: String?
    let inputParamCount: Int

    init(name: String, inputSummary: String, fullInput: String? = nil, output: String? = nil, inputParamCount: Int = 1) {
        self.name = name
        self.inputSummary = inputSummary
        self.fullInput = fullInput
        self.output = output
        self.inputParamCount = inputParamCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        inputSummary = try container.decode(String.self, forKey: .inputSummary)
        fullInput = try container.decodeIfPresent(String.self, forKey: .fullInput)
        output = try container.decodeIfPresent(String.self, forKey: .output)
        inputParamCount = try container.decodeIfPresent(Int.self, forKey: .inputParamCount) ?? 1
    }
}

/// Search scope for history queries.
enum SearchScope: Sendable, Equatable {
    case project(id: Int)
    case allProjects
}
