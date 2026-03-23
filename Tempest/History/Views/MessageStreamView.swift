import SwiftUI

struct MessageStreamView: View {
    let messages: [SessionMessage]
    let summary: SessionSummary
    var searchQuery: String = ""

    @State private var expandedMessages: Set<Int> = []
    @State private var currentMatchIndex: Int = 0

    /// Filter out empty messages and local commands
    private var visibleMessages: [SessionMessage] {
        messages.filter { msg in
            let hasText = msg.textContent != nil && !msg.textContent!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let visibleToolCalls = msg.toolCalls.filter { !ToolCallView.hiddenTools.contains($0.name) }
            let hasVisibleToolCalls = !visibleToolCalls.isEmpty

            // Skip messages with no visible content
            guard hasText || hasVisibleToolCalls else { return false }

            // Skip local command messages (e.g. /plugin, /reload-plugins)
            if let text = msg.textContent {
                if text.contains("<local-command") || text.contains("<local-command-caveat>") {
                    return false
                }
            }
            return true
        }
    }

    /// Message IDs that match the current search query
    private var matchingMessageIds: [Int] {
        guard !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let query = searchQuery.lowercased()
        return visibleMessages.compactMap { msg in
            let textMatch = msg.textContent?.lowercased().contains(query) ?? false
            let toolMatch = msg.toolCalls.contains { tc in
                tc.name.lowercased().contains(query) ||
                tc.inputSummary.lowercased().contains(query) ||
                (tc.fullInput?.lowercased().contains(query) ?? false)
            }
            let searchableMatch = msg.searchableText?.lowercased().contains(query) ?? false
            return (textMatch || toolMatch || searchableMatch) ? msg.id : nil
        }
    }

    private func isMatchingMessage(_ id: Int) -> Bool {
        matchingMessageIds.contains(id)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Match navigation bar
            if !matchingMessageIds.isEmpty {
                matchNavigationBar
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // Session header
                        sessionHeader

                        Divider()
                            .padding(.vertical, 8)

                        // Message list
                        ForEach(visibleMessages) { message in
                            messageRow(message)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(isMatchingMessage(message.id)
                                    ? Color.yellow.opacity(0.1) : Color.clear)
                                .id(message.id)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .onChange(of: matchingMessageIds) { _, newMatches in
                    currentMatchIndex = 0
                    if let firstId = newMatches.first {
                        withAnimation {
                            proxy.scrollTo(firstId, anchor: .center)
                        }
                    }
                }
                .onChange(of: currentMatchIndex) { _, newIndex in
                    if newIndex < matchingMessageIds.count {
                        withAnimation {
                            proxy.scrollTo(matchingMessageIds[newIndex], anchor: .center)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Match Navigation

    private var matchNavigationBar: some View {
        HStack(spacing: 12) {
            Text("\(min(currentMatchIndex + 1, matchingMessageIds.count)) of \(matchingMessageIds.count) matches")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Spacer()

            Button(action: {
                if currentMatchIndex > 0 {
                    currentMatchIndex -= 1
                }
            }) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentMatchIndex == 0)

            Button(action: {
                if currentMatchIndex < matchingMessageIds.count - 1 {
                    currentMatchIndex += 1
                }
            }) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentMatchIndex >= matchingMessageIds.count - 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.yellow.opacity(0.08))
    }

    // MARK: - Date Formatting

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatterNoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let displayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private static let timeOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private func formatDate(_ isoString: String) -> String {
        let date = Self.isoFormatter.date(from: isoString)
            ?? Self.isoFormatterNoFraction.date(from: isoString)
        guard let date else { return isoString }
        return Self.displayFormatter.string(from: date)
    }

    private static let shortDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    private func formatTime(_ isoString: String) -> String {
        let date = Self.isoFormatter.date(from: isoString)
            ?? Self.isoFormatterNoFraction.date(from: isoString)
        guard let date else { return isoString }
        return Self.shortDateTimeFormatter.string(from: date)
    }

    // MARK: - Session Header

    private var sessionHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(summary.displayTitle)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(2)

            HStack(spacing: 8) {
                if let date = summary.modifiedAt ?? summary.createdAt {
                    Text(formatDate(date))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                if let branch = summary.gitBranch {
                    Text(branch)
                        .font(.system(size: 11))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(4)
                }

                if let count = summary.messageCount {
                    Text("\(count) messages")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    // MARK: - Message Row

    @ViewBuilder
    private func messageRow(_ message: SessionMessage) -> some View {
        switch message.type {
        case "user":
            userMessageRow(message)
        case "assistant":
            assistantMessageRow(message)
        default:
            EmptyView()
        }
    }

    // MARK: - User Message

    /// Parse command invocation XML tags from user messages
    struct CommandInvocation {
        let commandName: String
        let args: String?
        let remainingText: String?
    }

    private func parseCommandInvocation(_ text: String) -> CommandInvocation? {
        // Match <command-name>...</command-name> pattern
        guard let nameRange = text.range(of: "<command-name>"),
              let nameEndRange = text.range(of: "</command-name>") else {
            return nil
        }

        let commandName = String(text[nameRange.upperBound..<nameEndRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
            // Strip leading / if present (e.g. "/superpowers-extended-cc:brainstorm")
            .replacingOccurrences(of: "^/", with: "", options: .regularExpression)

        // Extract args if present
        var args: String? = nil
        if let argsRange = text.range(of: "<command-args>"),
           let argsEndRange = text.range(of: "</command-args>") {
            args = String(text[argsRange.upperBound..<argsEndRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Get any text not inside tags
        var remaining = text
        // Remove all known tags and their content
        for pattern in [
            "<command-message>[^<]*</command-message>",
            "<command-name>[^<]*</command-name>",
            "<command-args>[\\s\\S]*?</command-args>"
        ] {
            remaining = remaining.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        remaining = remaining.trimmingCharacters(in: .whitespacesAndNewlines)
        let remainingText = remaining.isEmpty ? nil : remaining

        return CommandInvocation(commandName: commandName, args: args, remainingText: remainingText)
    }

    private func userMessageRow(_ message: SessionMessage) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // Person icon badge
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.accentColor)
                    .frame(width: 20, height: 20)
                Image(systemName: "person.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("YOU")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if let timestamp = message.timestamp {
                        Text(formatTime(timestamp))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }

                if let text = message.textContent {
                    if let invocation = parseCommandInvocation(text) {
                        CommandInvocationView(invocation: invocation)
                    } else {
                        Text(text)
                            .font(.system(size: 13))
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Assistant Message

    private func assistantMessageRow(_ message: SessionMessage) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // Claude sparkle icon badge
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        LinearGradient(
                            colors: [.orange, .orange.opacity(0.8)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 20, height: 20)
                Text("✦")
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("CLAUDE")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if let timestamp = message.timestamp {
                        Text(formatTime(timestamp))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }

                if let text = message.textContent {
                    let isExpanded = expandedMessages.contains(message.id)
                    // Only show truncation controls if text is long enough to truncate
                    let isLongText = text.count > 200 || text.filter({ $0 == "\n" }).count > 2
                    Text(text)
                        .font(.system(size: 13))
                        .lineLimit(isExpanded || !isLongText ? nil : 3)
                        .textSelection(.enabled)

                    if isLongText {
                        Button(action: {
                            if isExpanded {
                                expandedMessages.remove(message.id)
                            } else {
                                expandedMessages.insert(message.id)
                            }
                        }) {
                            Text(isExpanded ? "Show less ▴" : "Show more ▾")
                                .font(.system(size: 11))
                                .foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Tool calls (filter out hidden tools like ToolSearch)
                let visibleToolCalls = message.toolCalls.filter { !ToolCallView.hiddenTools.contains($0.name) }
                if !visibleToolCalls.isEmpty {
                    VStack(spacing: 3) {
                        ForEach(Array(visibleToolCalls.enumerated()), id: \.offset) { _, toolCall in
                            ToolCallView(toolCall: toolCall)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Command Invocation View

/// Renders a user's slash command invocation (e.g. /brainstorm) in a styled format
/// similar to tool calls — command name as header, args collapsible.
private struct CommandInvocationView: View {
    let invocation: MessageStreamView.CommandInvocation
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Remaining text (actual user message before/after the command)
            if let remaining = invocation.remainingText {
                Text(remaining)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .padding(.bottom, 2)
            }

            // Command block
            VStack(alignment: .leading, spacing: 0) {
                Button(action: { if invocation.args != nil { isExpanded.toggle() } }) {
                    HStack(spacing: 6) {
                        if invocation.args != nil {
                            Text(isExpanded ? "▼" : "▶")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "terminal")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text("/" + invocation.commandName)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)

                if isExpanded, let args = invocation.args {
                    Text(args)
                        .font(.system(size: 12))
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(Color.white.opacity(0.05))
            .cornerRadius(4)
        }
    }
}
