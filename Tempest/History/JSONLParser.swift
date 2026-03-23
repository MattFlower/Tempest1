import Foundation

/// Parses Claude Code JSONL session files into structured messages.
/// All methods are static — this type is never instantiated.
enum JSONLParser {

    enum ParseResult {
        case message(ParsedMessage)
        case skipped
    }

    struct ParsedMessage {
        let type: String        // "user", "assistant", "system"
        let uuid: String?
        let timestamp: String?
        let sessionId: String?
        let gitBranch: String?
        let textContent: String?
        let toolCalls: [ToolCallInfo]
        let searchableText: String?
    }

    // MARK: - Public API

    /// Parse a single JSONL line into a ParseResult.
    /// Throws on malformed JSON. Returns .skipped for noise record types.
    static func parseLine(_ line: String) throws -> ParseResult {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .skipped }

        guard let data = trimmed.data(using: .utf8) else {
            throw JSONLParserError.invalidEncoding
        }

        let raw = try JSONSerialization.jsonObject(with: data)
        guard let obj = raw as? [String: Any] else {
            throw JSONLParserError.notAnObject
        }

        guard let type = obj["type"] as? String else {
            return .skipped
        }

        // Skip known noise types
        switch type {
        case "queue-operation", "progress", "file-history-snapshot":
            return .skipped
        default:
            break
        }

        let uuid = obj["uuid"] as? String
        let timestamp = obj["timestamp"] as? String
        let sessionId = obj["sessionId"] as? String
        let gitBranch = obj["gitBranch"] as? String

        switch type {
        case "user":
            let textContent = extractUserContent(from: obj)
            let toolCalls: [ToolCallInfo] = []
            let searchableText = buildSearchableText(textContent: textContent, toolCalls: toolCalls)
            return .message(ParsedMessage(
                type: type,
                uuid: uuid,
                timestamp: timestamp,
                sessionId: sessionId,
                gitBranch: gitBranch,
                textContent: textContent,
                toolCalls: toolCalls,
                searchableText: searchableText
            ))

        case "assistant":
            let (textContent, toolCalls) = extractAssistantContent(from: obj)
            let searchableText = buildSearchableText(textContent: textContent, toolCalls: toolCalls)
            return .message(ParsedMessage(
                type: type,
                uuid: uuid,
                timestamp: timestamp,
                sessionId: sessionId,
                gitBranch: gitBranch,
                textContent: textContent,
                toolCalls: toolCalls,
                searchableText: searchableText
            ))

        case "system":
            let textContent = obj["content"] as? String
            return .message(ParsedMessage(
                type: type,
                uuid: uuid,
                timestamp: timestamp,
                sessionId: sessionId,
                gitBranch: gitBranch,
                textContent: textContent,
                toolCalls: [],
                searchableText: nil
            ))

        default:
            return .skipped
        }
    }

    /// Extract the tool input summary for a named tool.
    static func extractToolSummary(name: String, input: [String: Any]) -> String {
        switch name {
        case "Bash":
            if let command = input["command"] as? String { return command }
        case "Read":
            if let path = input["file_path"] as? String { return path }
        case "Grep":
            if let pattern = input["pattern"] as? String { return pattern }
        case "Edit", "Write":
            if let path = input["file_path"] as? String { return path }
        case "Skill":
            if let skill = input["skill"] as? String { return skill }
        case "Agent":
            if let desc = input["description"] as? String { return desc }
        case "TaskCreate":
            if let subject = input["subject"] as? String { return subject }
        case "TaskUpdate":
            if let taskId = input["taskId"] as? String { return taskId }
        default:
            break
        }
        // Fallback: tool name + sorted input keys
        let keys = input.keys.sorted().joined(separator: " ")
        return "\(name) \(keys)"
    }

    /// Parse an entire JSONL file starting from a byte offset.
    /// Returns parsed messages and the byte offset immediately after the last processed byte.
    static func parseFile(
        at url: URL,
        fromOffset: Int
    ) throws -> (parsed: [ParsedMessage], endOffset: Int) {
        let fileData = try Data(contentsOf: url)
        guard fromOffset < fileData.count else {
            return (parsed: [], endOffset: fromOffset)
        }

        let slice = fileData[fromOffset...]
        let newlineByte: UInt8 = 0x0A  // '\n'

        var parsed: [ParsedMessage] = []
        var lineStart = slice.startIndex

        while lineStart < slice.endIndex {
            // Find end of line
            let lineEnd: Data.Index
            if let nl = slice[lineStart...].firstIndex(of: newlineByte) {
                lineEnd = nl
            } else {
                lineEnd = slice.endIndex
            }

            let lineSlice = slice[lineStart..<lineEnd]
            if !lineSlice.isEmpty, let lineString = String(data: Data(lineSlice), encoding: .utf8) {
                let trimmed = lineString.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    if let result = try? parseLine(trimmed) {
                        if case .message(let msg) = result {
                            parsed.append(msg)
                        }
                    }
                }
            }

            // Advance past the newline (if present)
            if lineEnd < slice.endIndex {
                lineStart = slice.index(after: lineEnd)
            } else {
                lineStart = slice.endIndex
            }
        }

        let endOffset = fromOffset + slice.count
        return (parsed: parsed, endOffset: endOffset)
    }

    // MARK: - Helpers

    static func buildSearchableText(textContent: String?, toolCalls: [ToolCallInfo]) -> String? {
        var parts: [String] = []
        if let text = textContent, !text.isEmpty {
            parts.append(text)
        }
        for call in toolCalls {
            parts.append(call.name)
            if !call.inputSummary.isEmpty {
                parts.append(call.inputSummary)
            }
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " ")
    }

    // MARK: - Private extraction

    private static func extractUserContent(from obj: [String: Any]) -> String? {
        guard let message = obj["message"] as? [String: Any] else { return nil }
        return message["content"] as? String
    }

    private static func extractAssistantContent(
        from obj: [String: Any]
    ) -> (textContent: String?, toolCalls: [ToolCallInfo]) {
        guard let message = obj["message"] as? [String: Any],
              let contentBlocks = message["content"] as? [[String: Any]] else {
            return (nil, [])
        }

        var textParts: [String] = []
        var toolCalls: [ToolCallInfo] = []

        for block in contentBlocks {
            guard let blockType = block["type"] as? String else { continue }
            switch blockType {
            case "text":
                if let text = block["text"] as? String, !text.isEmpty {
                    textParts.append(text)
                }
            case "tool_use":
                let name = block["name"] as? String ?? "Unknown"
                let inputRaw = block["input"] as? [String: Any] ?? [:]
                let summary = extractToolSummary(name: name, input: inputRaw)
                let fullInput: String?
                if let inputData = try? JSONSerialization.data(withJSONObject: inputRaw, options: [.prettyPrinted, .sortedKeys]),
                   let inputString = String(data: inputData, encoding: .utf8) {
                    fullInput = inputString
                } else {
                    fullInput = nil
                }
                toolCalls.append(ToolCallInfo(name: name, inputSummary: summary, fullInput: fullInput, inputParamCount: inputRaw.count))
            default:
                break
            }
        }

        let textContent = textParts.isEmpty ? nil : textParts.joined(separator: "\n")
        return (textContent, toolCalls)
    }
}

// MARK: - Errors

enum JSONLParserError: Error {
    case invalidEncoding
    case notAnObject
}
