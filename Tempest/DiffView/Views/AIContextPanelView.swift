import SwiftUI

struct AIContextPanelView: View {
    let context: FileAIContext?
    let timeline: FileChangeTimeline?
    @Binding var currentChangeIndex: Int

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("AI Context")
                    .font(.headline)
                    .foregroundStyle(.purple)

                if let context, let session = context.sessions.first {
                    Text(session.sessionSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer()

                if let timeline, timeline.changes.count > 1 {
                    HStack(spacing: 8) {
                        Text("Change \(currentChangeIndex + 1) of \(timeline.changes.count)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.purple)

                        Button("Prev") {
                            if currentChangeIndex > 0 {
                                currentChangeIndex -= 1
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(currentChangeIndex <= 0)

                        Button("Next") {
                            if currentChangeIndex < timeline.changes.count - 1 {
                                currentChangeIndex += 1
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(currentChangeIndex >= timeline.changes.count - 1)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))

            Divider()

            // Content
            if let context {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(context.sessions) { session in
                                ForEach(Array(session.messages.enumerated()), id: \.offset) { index, message in
                                    if let text = message.textContent, !text.isEmpty {
                                        MessageBubbleView(message: message)
                                    }

                                    // Show tool calls as waypoints
                                    ForEach(session.fileChanges.filter({ $0.messageIndex == message.messageIndex })) { event in
                                        ToolCallWaypointView(
                                            event: event,
                                            isCurrent: isCurrentWaypoint(event)
                                        )
                                        .id("waypoint-\(event.id)")
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                    .onAppear {
                        scrollToCurrentWaypoint(proxy: proxy)
                    }
                    .onChange(of: currentChangeIndex) { _, _ in
                        scrollToCurrentWaypoint(proxy: proxy)
                    }
                    .onChange(of: context.filePath) { _, _ in
                        scrollToCurrentWaypoint(proxy: proxy)
                    }
                }
            } else {
                VStack {
                    Spacer()
                    Text("No AI context for this file")
                        .foregroundStyle(.secondary)
                        .font(.body)
                    Text("This file was not modified by Claude")
                        .foregroundStyle(.tertiary)
                        .font(.caption)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// All file change events across all sessions, in the same order as the timeline.
    private var allFileChangeEvents: [FileChangeEvent] {
        guard let context else { return [] }
        return context.sessions.flatMap(\.fileChanges)
    }

    private func isCurrentWaypoint(_ event: FileChangeEvent) -> Bool {
        let events = allFileChangeEvents
        guard currentChangeIndex >= 0, currentChangeIndex < events.count else { return false }
        return events[currentChangeIndex].id == event.id
    }

    private func scrollToCurrentWaypoint(proxy: ScrollViewProxy) {
        let events = allFileChangeEvents
        guard currentChangeIndex >= 0, currentChangeIndex < events.count else { return }
        let event = events[currentChangeIndex]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            withAnimation {
                proxy.scrollTo("waypoint-\(event.id)", anchor: .center)
            }
        }
    }
}

struct MessageBubbleView: View {
    let message: SessionMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(message.type == "user" ? "You" : "Claude")
                .font(.caption2)
                .foregroundStyle(message.type == "user" ? .cyan : .blue)

            formattedContent
                .font(.caption)
                .foregroundStyle(.primary)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(message.type == "user"
                            ? Color.cyan.opacity(0.1)
                            : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(
                            message.type == "user"
                                ? Color.cyan.opacity(0.3)
                                : Color.clear,
                            lineWidth: 1
                        )
                )
        }
    }

    @ViewBuilder
    private var formattedContent: some View {
        let text = message.textContent ?? ""
        if let command = Self.parseCommand(from: text) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("/\(command.name)")
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.cyan)
                }
                if !command.args.isEmpty {
                    Text(Self.truncate(command.args, to: 250))
                        .font(.caption)
                }
            }
        } else {
            Text(Self.truncate(Self.stripTags(text), to: 300))
        }
    }

    private struct ParsedCommand {
        let name: String
        let args: String
    }

    private static func parseCommand(from text: String) -> ParsedCommand? {
        // Match <command-name>/name</command-name> pattern
        let namePattern = #"<command-name>\s*/?([^<]+?)\s*</command-name>"#
        guard let nameRegex = try? NSRegularExpression(pattern: namePattern),
              let nameMatch = nameRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let nameRange = Range(nameMatch.range(at: 1), in: text) else {
            return nil
        }
        let name = String(text[nameRange])

        // Extract args from <command-args>...</command-args>
        let argsPattern = #"<command-args>\s*([\s\S]*?)\s*</command-args>"#
        var args = ""
        if let argsRegex = try? NSRegularExpression(pattern: argsPattern),
           let argsMatch = argsRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let argsRange = Range(argsMatch.range(at: 1), in: text) {
            args = String(text[argsRange])
        }

        return ParsedCommand(name: name, args: args)
    }

    private static func stripTags(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func truncate(_ text: String, to limit: Int) -> String {
        if text.count > limit {
            return String(text.prefix(limit)) + "..."
        }
        return text
    }
}

struct ToolCallWaypointView: View {
    let event: FileChangeEvent
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil.line")
                .font(.caption)
                .foregroundStyle(.purple)

            Text(event.toolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.purple)

            Text(event.inputSummary)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer()

            if isCurrent {
                Text("CURRENT")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.purple)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isCurrent ? Color.purple.opacity(0.15) : Color.purple.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(
                    isCurrent ? Color.purple : Color.purple.opacity(0.2),
                    lineWidth: 1
                )
        )
    }
}
