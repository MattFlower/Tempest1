import SwiftUI

enum PaletteMode {
    case commands
    case files
}

struct CommandPaletteView: View {
    let mode: PaletteMode
    let commands: [PaletteCommand]
    let workspacePath: URL?
    let onFileOpenInTab: ((String) -> Void)?
    let onFileOpenInPane: ((String) -> Void)?
    let onDismiss: () -> Void

    @State private var searchText = ""
    @State private var selectedIndex = 0
    @State private var keyMonitor: Any?
    @State private var allFiles: [String] = []
    @State private var isLoadingFiles = true

    init(commands: [PaletteCommand], onDismiss: @escaping () -> Void) {
        self.mode = .commands
        self.commands = commands
        self.workspacePath = nil
        self.onFileOpenInTab = nil
        self.onFileOpenInPane = nil
        self.onDismiss = onDismiss
    }

    init(workspacePath: URL, onOpenInTab: @escaping (String) -> Void,
         onOpenInPane: @escaping (String) -> Void, onDismiss: @escaping () -> Void) {
        self.mode = .files
        self.commands = []
        self.workspacePath = workspacePath
        self.onFileOpenInTab = onOpenInTab
        self.onFileOpenInPane = onOpenInPane
        self.onDismiss = onDismiss
    }

    // MARK: - Filtered Items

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

    private var filteredFiles: [String] {
        FileFinder.filter(files: allFiles, query: searchText)
    }

    private var itemCount: Int {
        switch mode {
        case .commands: filteredCommands.count
        case .files: filteredFiles.count
        }
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            // Search field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(mode == .commands ? "Search commands..." : "Search files...", text: $searchText)
                    .textFieldStyle(.plain)
                    .onChange(of: searchText) { _, _ in
                        selectedIndex = 0
                    }
            }
            .padding(12)

            Divider()

            // Results
            switch mode {
            case .commands:
                commandResults
            case .files:
                fileResults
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
            if mode == .files {
                loadFiles()
            }
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    // MARK: - Command Results

    private var commandResults: some View {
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
                            executeCommand(item.command, mode: .tab)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 350)
            .onChange(of: selectedIndex) { _, _ in
                if let id = filteredCommands[safe: selectedIndex]?.command.id {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
            .onChange(of: searchText) { _, _ in
                if let id = filteredCommands[safe: selectedIndex]?.command.id {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    // MARK: - File Results

    private var fileResults: some View {
        ScrollViewReader { proxy in
            if isLoadingFiles {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: 350)
            } else if filteredFiles.isEmpty {
                Text("No files found")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: 350)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(filteredFiles.enumerated()), id: \.offset) { index, filePath in
                            FileRow(
                                filePath: filePath,
                                workspacePath: workspacePath?.path ?? "",
                                isSelected: index == selectedIndex
                            )
                            .id(index)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedIndex = index
                                executeFileOpen(inPane: false)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 350)
                .onChange(of: selectedIndex) { _, _ in
                    proxy.scrollTo(selectedIndex, anchor: .center)
                }
                .onChange(of: searchText) { _, _ in
                    proxy.scrollTo(selectedIndex, anchor: .center)
                }
            }
        }
    }

    // MARK: - Actions

    private func executeCommand(_ command: PaletteCommand, mode: CommandOpenMode) {
        onDismiss()
        command.action(mode)
    }

    private func executeFileOpen(inPane: Bool) {
        guard !filteredFiles.isEmpty, selectedIndex < filteredFiles.count else { return }
        let path = filteredFiles[selectedIndex]
        onDismiss()
        if inPane {
            onFileOpenInPane?(path)
        } else {
            onFileOpenInTab?(path)
        }
    }

    private func loadFiles() {
        guard let workspacePath else { return }
        let finder = FileFinder(workspacePath: workspacePath)
        Task {
            let files = await finder.findFiles()
            await MainActor.run {
                allFiles = files
                isLoadingFiles = false
            }
        }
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
            if selectedIndex < itemCount - 1 { selectedIndex += 1 }
            return true

        case 36: // Return
            switch mode {
            case .commands:
                if let item = filteredCommands[safe: selectedIndex] {
                    executeCommand(item.command, mode: .tab)
                }
            case .files:
                executeFileOpen(inPane: false)
            }
            return true

        case 53: // Escape
            onDismiss()
            return true

        case 123: // Left arrow
            switch mode {
            case .commands:
                if let item = filteredCommands[safe: selectedIndex], item.command.canOpenAsPane {
                    executeCommand(item.command, mode: .paneLeft)
                }
            case .files:
                executeFileOpen(inPane: true)
            }
            return true

        case 124: // Right arrow
            switch mode {
            case .commands:
                if let item = filteredCommands[safe: selectedIndex], item.command.canOpenAsPane {
                    executeCommand(item.command, mode: .paneRight)
                }
            case .files:
                executeFileOpen(inPane: true)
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

// MARK: - File Row

private struct FileRow: View {
    let filePath: String
    let workspacePath: String
    let isSelected: Bool

    private var relativePath: String {
        if filePath.hasPrefix(workspacePath) {
            let start = filePath.index(filePath.startIndex, offsetBy: workspacePath.count + 1)
            return String(filePath[start...])
        }
        return filePath
    }

    private var fileName: String {
        (filePath as NSString).lastPathComponent
    }

    private var directory: String {
        let rel = relativePath
        let dir = (rel as NSString).deletingLastPathComponent
        return dir.isEmpty ? "" : dir
    }

    var body: some View {
        HStack {
            Image(systemName: "doc.text")
                .foregroundStyle(.secondary)
                .font(.system(size: 12))
            VStack(alignment: .leading, spacing: 1) {
                Text(fileName)
                    .font(.system(size: 13, weight: .medium))
                if !directory.isEmpty {
                    Text(directory)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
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
