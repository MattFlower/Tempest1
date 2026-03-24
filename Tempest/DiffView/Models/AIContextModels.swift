import Foundation

struct FileAIContext: Sendable {
    let filePath: String
    let sessions: [AISessionContext]
    let totalChanges: Int
}

struct AISessionContext: Identifiable, Sendable {
    let id: String
    let sessionSummary: String
    let messages: [SessionMessage]
    let fileChanges: [FileChangeEvent]
}

struct FileChangeEvent: Identifiable, Sendable {
    let id: UUID
    let messageIndex: Int
    let toolName: String
    let inputSummary: String
    let timestamp: Date?

    init(messageIndex: Int, toolName: String, inputSummary: String, timestamp: Date? = nil) {
        self.id = UUID()
        self.messageIndex = messageIndex
        self.toolName = toolName
        self.inputSummary = inputSummary
        self.timestamp = timestamp
    }
}

struct FileChangeTimeline: Sendable {
    let filePath: String
    let changes: [FileVersionChange]
    var currentIndex: Int

    var canGoBack: Bool { currentIndex > 0 }
    var canGoForward: Bool { currentIndex < changes.count - 1 }
    var currentChange: FileVersionChange? {
        guard currentIndex >= 0, currentIndex < changes.count else { return nil }
        return changes[currentIndex]
    }
}

struct FileVersionChange: Identifiable, Sendable {
    let id: UUID
    let index: Int
    let timestamp: Date?
    let sessionId: String
    let toolName: String
    let detail: ToolChangeDetail
    let conversationContext: String

    init(index: Int, timestamp: Date? = nil, sessionId: String, toolName: String, detail: ToolChangeDetail, conversationContext: String) {
        self.id = UUID()
        self.index = index
        self.timestamp = timestamp
        self.sessionId = sessionId
        self.toolName = toolName
        self.detail = detail
        self.conversationContext = conversationContext
    }
}

enum ToolChangeDetail: Sendable {
    case edit(oldString: String, newString: String)
    case write(fullContent: String)
    case unknown(summary: String)
}
