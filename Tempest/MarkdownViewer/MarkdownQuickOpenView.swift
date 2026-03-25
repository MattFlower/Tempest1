import SwiftUI

struct MarkdownQuickOpenView: View {
    let workspacePath: URL
    let onOpenInTab: (String) -> Void
    let onOpenInPane: (String) -> Void
    let onDismiss: () -> Void

    @State private var searchQuery: String = ""
    @State private var allFiles: [String] = []
    @State private var isLoading: Bool = true
    @State private var selectedIndex: Int = 0

    private var filteredFiles: [String] {
        MarkdownFileFinder.filter(files: allFiles, query: searchQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search field
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search markdown files...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .onSubmit {
                        openSelected(inPane: false)
                    }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05))

            Divider()

            // File list
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredFiles.isEmpty {
                Text("No markdown files found")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(Array(filteredFiles.enumerated()), id: \.offset) { index, filePath in
                        FileRow(
                            filePath: filePath,
                            workspacePath: workspacePath.path,
                            isSelected: index == selectedIndex
                        )
                        .id(index)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedIndex = index
                            openSelected(inPane: false)
                        }
                    }
                    .listStyle(.plain)
                    .onChange(of: selectedIndex) { _, newValue in
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }

            Divider()

            // Hint bar
            HStack {
                Text("↵ Open in tab")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("│")
                    .foregroundStyle(.quaternary)
                Text("→ Open in pane")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("esc to close")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.03))
        }
        .frame(width: 500, height: 400)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onAppear {
            loadFiles()
        }
        .onKeyPress(.upArrow) {
            if selectedIndex > 0 { selectedIndex -= 1 }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if selectedIndex < filteredFiles.count - 1 { selectedIndex += 1 }
            return .handled
        }
        .onKeyPress(.rightArrow) {
            openSelected(inPane: true)
            return .handled
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
        .onChange(of: searchQuery) { _, _ in
            selectedIndex = 0
        }
    }

    private func loadFiles() {
        let finder = MarkdownFileFinder(workspacePath: workspacePath)
        Task {
            let files = await finder.findMarkdownFiles()
            await MainActor.run {
                allFiles = files
                isLoading = false
            }
        }
    }

    private func openSelected(inPane: Bool) {
        guard !filteredFiles.isEmpty, selectedIndex < filteredFiles.count else { return }
        let path = filteredFiles[selectedIndex]
        if inPane {
            onOpenInPane(path)
        } else {
            onOpenInTab(path)
        }
    }
}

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
        .padding(.vertical, 2)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
    }
}
