import Foundation

/// Fallback provider when no HistoryStore is available.
struct NoOpAIContextProvider: AIContextProvider {
    func context(for filePath: String, in workspace: TempestWorkspace) async -> FileAIContext? { nil }
    func timeline(for filePath: String, in workspace: TempestWorkspace) async -> FileChangeTimeline? { nil }
}

protocol AIContextProvider: Sendable {
    func context(for filePath: String, in workspace: TempestWorkspace) async -> FileAIContext?
    func timeline(for filePath: String, in workspace: TempestWorkspace) async -> FileChangeTimeline?
}

/// Maps file paths to Claude session data by searching JSONL history via HistoryStore.
final class HistoryAIContextProvider: AIContextProvider, @unchecked Sendable {
    private let store: HistoryStore

    init(store: HistoryStore) {
        self.store = store
    }

    func context(for filePath: String, in workspace: TempestWorkspace) async -> FileAIContext? {
        let scope = searchScope(for: workspace)
        let matchingSessions = await store.sessionsWithToolCallsForFile(filePath, scope: scope)

        guard !matchingSessions.isEmpty else { return nil }

        var sessionContexts: [AISessionContext] = []
        var totalChanges = 0

        for summary in matchingSessions {
            let messages = await store.messages(forSession: summary.id)
            let fileChanges = extractFileChanges(from: messages, filePath: filePath)
            totalChanges += fileChanges.count

            if !fileChanges.isEmpty {
                sessionContexts.append(AISessionContext(
                    id: summary.id,
                    sessionSummary: summary.displayTitle,
                    messages: messages,
                    fileChanges: fileChanges
                ))
            }
        }

        guard !sessionContexts.isEmpty else { return nil }

        return FileAIContext(
            filePath: filePath,
            sessions: sessionContexts,
            totalChanges: totalChanges
        )
    }

    func timeline(for filePath: String, in workspace: TempestWorkspace) async -> FileChangeTimeline? {
        guard let context = await context(for: filePath, in: workspace) else { return nil }

        var changes: [FileVersionChange] = []
        var globalIndex = 0

        for session in context.sessions {
            for event in session.fileChanges {
                let detail = extractChangeDetail(from: session.messages, at: event.messageIndex, filePath: filePath)
                let surroundingContext = extractConversationContext(from: session.messages, around: event.messageIndex)

                changes.append(FileVersionChange(
                    index: globalIndex,
                    timestamp: event.timestamp,
                    sessionId: session.id,
                    toolName: event.toolName,
                    detail: detail,
                    conversationContext: surroundingContext
                ))
                globalIndex += 1
            }
        }

        guard !changes.isEmpty else { return nil }

        return FileChangeTimeline(
            filePath: filePath,
            changes: changes,
            currentIndex: 0
        )
    }

    // MARK: - Private

    private func searchScope(for workspace: TempestWorkspace) -> SearchScope {
        // Search across all projects, not just the current workspace.
        // In a jj workflow, files are often created in one workspace and
        // merged into others. The edit history lives in the original
        // workspace's project directory, not the current one.
        return .allProjects
    }

    private func extractFileChanges(from messages: [SessionMessage], filePath: String) -> [FileChangeEvent] {
        let fileName = (filePath as NSString).lastPathComponent
        var events: [FileChangeEvent] = []

        for message in messages where message.type == "assistant" {
            for toolCall in message.toolCalls {
                let isFileRelated = ["Edit", "Write"].contains(toolCall.name)
                let matchesPath = toolCall.inputSummary.contains(filePath)
                    || toolCall.inputSummary.contains(fileName)
                    || (toolCall.fullInput?.contains(filePath) ?? false)

                if isFileRelated && matchesPath {
                    let timestamp: Date?
                    if let ts = message.timestamp {
                        let formatter = ISO8601DateFormatter()
                        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                        timestamp = formatter.date(from: ts)
                    } else {
                        timestamp = nil
                    }

                    events.append(FileChangeEvent(
                        messageIndex: message.messageIndex,
                        toolName: toolCall.name,
                        inputSummary: toolCall.inputSummary,
                        timestamp: timestamp
                    ))
                }
            }
        }

        return events
    }

    private func extractChangeDetail(from messages: [SessionMessage], at messageIndex: Int, filePath: String) -> ToolChangeDetail {
        guard let message = messages.first(where: { $0.messageIndex == messageIndex }) else {
            return .unknown(summary: "No message found")
        }

        let fileName = (filePath as NSString).lastPathComponent

        for toolCall in message.toolCalls {
            let matchesPath = toolCall.inputSummary.contains(filePath)
                || toolCall.inputSummary.contains(fileName)
                || (toolCall.fullInput?.contains(filePath) ?? false)

            guard matchesPath else { continue }

            if toolCall.name == "Edit", let fullInput = toolCall.fullInput,
               let inputData = fullInput.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: inputData) as? [String: Any] {
                let oldString = json["old_string"] as? String ?? ""
                let newString = json["new_string"] as? String ?? ""
                return .edit(oldString: oldString, newString: newString)
            }

            if toolCall.name == "Write", let fullInput = toolCall.fullInput,
               let inputData = fullInput.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: inputData) as? [String: Any] {
                let content = json["content"] as? String ?? ""
                return .write(fullContent: content)
            }

            return .unknown(summary: toolCall.inputSummary)
        }

        return .unknown(summary: "No matching tool call found")
    }

    private func extractConversationContext(from messages: [SessionMessage], around messageIndex: Int) -> String {
        // Get up to 2 messages before and 1 after for context
        let start = max(0, messageIndex - 2)
        let end = min(messages.count - 1, messageIndex + 1)

        let contextMessages = messages.filter { $0.messageIndex >= start && $0.messageIndex <= end }
        return contextMessages.compactMap { msg in
            guard let text = msg.textContent, !text.isEmpty else { return nil }
            let prefix = msg.type == "user" ? "You" : "Claude"
            let truncated = text.count > 200 ? String(text.prefix(200)) + "..." : text
            return "\(prefix): \(truncated)"
        }.joined(separator: "\n")
    }
}
