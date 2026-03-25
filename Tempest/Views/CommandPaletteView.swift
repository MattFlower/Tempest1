import SwiftUI

struct CommandPaletteView: View {
    let commands: [PaletteCommand]
    let onDismiss: () -> Void

    @State private var searchText = ""
    @State private var selectedIndex = 0
    @State private var keyMonitor: Any?

    private var filteredCommands: [(command: PaletteCommand, match: FuzzyMatchResult)] {
        if searchText.isEmpty {
            return commands.map { ($0, FuzzyMatchResult(indices: [], score: 0)) }
        }
        return commands.compactMap { cmd in
            guard let match = fuzzyMatch(query: searchText, in: cmd.label) else { return nil }
            return (cmd, match)
        }
        .sorted { $0.match.score > $1.match.score }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search commands...", text: $searchText)
                    .textFieldStyle(.plain)
                    .onChange(of: searchText) { _, _ in
                        selectedIndex = 0
                    }
            }
            .padding(12)

            Divider()

            // Results list
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(filteredCommands.enumerated()), id: \.element.command.id) { index, item in
                            CommandRow(
                                command: item.command,
                                matchIndices: item.match.indices,
                                isSelected: index == selectedIndex
                            )
                            .id(item.command.id)
                            .onTapGesture {
                                execute(item.command, mode: .tab)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 350)
                .onChange(of: selectedIndex) { _, _ in
                    scrollToSelected(proxy: proxy)
                }
                .onChange(of: searchText) { _, _ in
                    scrollToSelected(proxy: proxy)
                }
            }

            Divider()

            // Footer hints
            HStack(spacing: 16) {
                FooterHint(keys: "↑↓", label: "navigate")
                FooterHint(keys: "⏎", label: "open tab")
                FooterHint(keys: "←", label: "pane left")
                FooterHint(keys: "→", label: "pane right")
                FooterHint(keys: "esc", label: "dismiss")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(width: 450)
        .background(.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
        .onAppear {
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    private func scrollToSelected(proxy: ScrollViewProxy) {
        if let id = filteredCommands[safe: selectedIndex]?.command.id {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    private func execute(_ command: PaletteCommand, mode: CommandOpenMode) {
        onDismiss()
        command.action(mode)
    }

    // MARK: - Key Event Monitor

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            return handleKeyEvent(event) ? nil : event
        }

        // Focus the search field after a brief delay to ensure the view is ready
        DispatchQueue.main.async {
            NSApp.keyWindow?.makeFirstResponder(
                NSApp.keyWindow?.contentView?.findTextField()
            )
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    /// Returns true if the event was consumed, false to pass through.
    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case 126: // Up arrow
            if selectedIndex > 0 { selectedIndex -= 1 }
            return true

        case 125: // Down arrow
            if selectedIndex < filteredCommands.count - 1 { selectedIndex += 1 }
            return true

        case 36: // Return
            if let item = filteredCommands[safe: selectedIndex] {
                execute(item.command, mode: .tab)
            }
            return true

        case 53: // Escape
            onDismiss()
            return true

        case 123: // Left arrow
            if let item = filteredCommands[safe: selectedIndex], item.command.canOpenAsPane {
                execute(item.command, mode: .paneLeft)
            }
            return true

        case 124: // Right arrow
            if let item = filteredCommands[safe: selectedIndex], item.command.canOpenAsPane {
                execute(item.command, mode: .paneRight)
            }
            return true

        default:
            return false // Pass through to TextField for text input
        }
    }
}

// MARK: - Command Row

private struct CommandRow: View {
    let command: PaletteCommand
    let matchIndices: [Int]
    let isSelected: Bool

    var body: some View {
        HStack {
            highlightedLabel
            Spacer()
            if command.canOpenAsPane {
                Text("⇄")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
            if let hint = command.shortcutHint {
                Text(hint)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private var highlightedLabel: some View {
        let chars = Array(command.label)
        let indexSet = Set(matchIndices)
        var result = Text("")
        for (i, char) in chars.enumerated() {
            let segment = Text(String(char))
            if indexSet.contains(i) {
                result = result + segment.bold().foregroundColor(.primary)
            } else {
                result = result + segment.foregroundColor(.secondary)
            }
        }
        return result.font(.system(size: 13))
    }
}

// MARK: - Footer Hint

private struct FooterHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys).fontWeight(.medium)
            Text(label)
        }
        .font(.system(size: 10))
        .foregroundStyle(.tertiary)
    }
}

// MARK: - Safe Array Access

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - NSView TextField Finder

private extension NSView {
    func findTextField() -> NSTextField? {
        if let textField = self as? NSTextField {
            return textField
        }
        for subview in subviews {
            if let found = subview.findTextField() {
                return found
            }
        }
        return nil
    }
}
