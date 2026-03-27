import SwiftUI

struct DiffView<Renderer: DiffRendering>: View {
    let workspace: TempestWorkspace
    let diffProvider: DiffProvider
    let aiContextProvider: AIContextProvider
    let renderer: Renderer
    var onOpenInEditor: ((String, Int?) -> Void)?

    @State private var diffSet: DiffSet?
    @State private var selectedFilePath: String?
    @State private var aiContext: FileAIContext?
    @State private var timeline: FileChangeTimeline?
    @State private var currentChangeIndex: Int = 0
    @State private var aiContextPaths: Set<String> = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var hunkIndex: Int = 0
    @State private var displayMode: DiffDisplayMode = .sideBySide
    @State private var diffScope: DiffScope = .currentChange
    @State private var aiPanelRatio: CGFloat = 0.3

    var body: some View {
        VStack(spacing: 0) {
            if isLoading {
                ProgressView("Loading changes...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = errorMessage {
                ContentUnavailableView(
                    "Error Loading Diff",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else if let diffSet, diffSet.files.isEmpty {
                ContentUnavailableView(
                    "No Changes",
                    systemImage: "checkmark.circle",
                    description: Text(diffScope == .currentChange
                        ? "This workspace has no uncommitted changes."
                        : "No changes found between trunk and the current state.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let diffSet {
                HSplitView {
                    // File tree sidebar
                    FileTreeView(
                        files: diffSet.files,
                        selectedFilePath: $selectedFilePath,
                        diffScope: $diffScope,
                        aiContextPaths: aiContextPaths,
                        onOpenInEditor: { filePath in
                            onOpenInEditor?(filePath, nil)
                        }
                    )
                    .frame(minWidth: 180, idealWidth: 220, maxWidth: 350)

                    // Right side: diff + AI panel
                    VStack(spacing: 0) {
                        if let selectedFile = selectedFile {
                            // Diff header
                            DiffHeaderView(
                                file: selectedFile,
                                hunkIndex: hunkIndex,
                                totalHunks: selectedFile.hunks.count,
                                displayMode: $displayMode,
                                onPreviousHunk: { hunkIndex = max(0, hunkIndex - 1) },
                                onNextHunk: { hunkIndex = min(selectedFile.hunks.count - 1, hunkIndex + 1) }
                            )

                            Divider()

                            // Diff content + AI panel with draggable divider
                            GeometryReader { geo in
                                let diffHeight = geo.size.height * (1 - aiPanelRatio)
                                let aiHeight = geo.size.height * aiPanelRatio

                                VStack(spacing: 0) {
                                    // Diff renderer
                                    renderer.makeView(fileDiff: selectedFile, rawDiff: selectedFile.rawDiff, displayMode: displayMode, onOpenAtLine: { line in
                                        onOpenInEditor?(selectedFile.path, line)
                                    })
                                        .frame(height: diffHeight)

                                    // Purple divider (draggable)
                                    Rectangle()
                                        .fill(Color.purple)
                                        .frame(height: 2)
                                        .gesture(
                                            DragGesture()
                                                .onChanged { value in
                                                    let newRatio = 1 - ((value.location.y + diffHeight) / geo.size.height)
                                                    aiPanelRatio = max(0.1, min(0.6, newRatio))
                                                }
                                        )
                                        .onHover { hovering in
                                            if hovering {
                                                NSCursor.resizeUpDown.push()
                                            } else {
                                                NSCursor.pop()
                                            }
                                        }

                                    // AI context panel
                                    AIContextPanelView(
                                        context: aiContext,
                                        timeline: timeline,
                                        currentChangeIndex: $currentChangeIndex
                                    )
                                    .frame(height: aiHeight)
                                }
                            }
                        } else {
                            ContentUnavailableView(
                                "Select a File",
                                systemImage: "doc.text",
                                description: Text("Choose a file from the sidebar to view its changes.")
                            )
                        }
                    }
                }
            }
        }
        .task {
            await loadDiff()
        }
        .onChange(of: diffScope) { _, _ in
            selectedFilePath = nil
            Task { await loadDiff() }
        }
        .onChange(of: selectedFilePath) { _, newPath in
            hunkIndex = 0
            currentChangeIndex = 0
            Task {
                await loadAIContext(for: newPath)
            }
        }
    }

    private var selectedFile: FileDiff? {
        guard let path = selectedFilePath else { return nil }
        return diffSet?.files.first { $0.path == path }
    }

    private func loadDiff() async {
        isLoading = true
        errorMessage = nil

        do {
            let result = try await diffProvider.fetchDiff(for: workspace, scope: diffScope)
            diffSet = result

            // Auto-select first file
            if selectedFilePath == nil, let first = result.files.first {
                selectedFilePath = first.path
            }

            // Load AI context indicators for all files
            await loadAIContextIndicators(for: result.files)

            isLoading = false
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func loadAIContextIndicators(for files: [FileDiff]) async {
        var paths: Set<String> = []
        for file in files {
            if let context = await aiContextProvider.context(for: file.path, in: workspace) {
                if !context.sessions.isEmpty {
                    paths.insert(file.path)
                }
            }
        }
        aiContextPaths = paths
    }

    private func loadAIContext(for filePath: String?) async {
        guard let path = filePath else {
            aiContext = nil
            timeline = nil
            return
        }

        aiContext = await aiContextProvider.context(for: path, in: workspace)
        timeline = await aiContextProvider.timeline(for: path, in: workspace)
    }
}
