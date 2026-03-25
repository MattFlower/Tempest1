# Universal File Palette Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the markdown-only quick open palette with a universal file palette that opens any file — markdown in the viewer, everything else in neovim.

**Architecture:** Evolve `MarkdownFileFinder` → `FileFinder` and `MarkdownQuickOpenView` → `FileQuickOpenView` into a new `FilePalette/` directory. Add `PaneTabKind.editor` for neovim tabs. Dispatch logic in `WorkspaceDetailView` routes `.md` to the existing markdown viewer and everything else to a new `createEditorSession` on `SessionManager`.

**Tech Stack:** Swift, SwiftUI, GhosttyTerminal (libghostty), XCTest

---

### Task 1: Data Model — Add PaneTabKind.editor

**Files:**
- Modify: `Tempest/Models/PaneNode.swift:4-9`

- [ ] **Step 1: Add `.editor` case to `PaneTabKind`**

In `Tempest/Models/PaneNode.swift`, add the new case:

```swift
enum PaneTabKind {
    case claude
    case shell
    case historyViewer
    case browser
    case markdownViewer
    case editor
}
```

- [ ] **Step 2: Build to verify no exhaustive switch errors**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: Build errors in `SessionStateManager.swift` snapshot switch (this is expected — we fix it in Task 2).

- [ ] **Step 3: Commit**

```bash
jj commit -m "Add PaneTabKind.editor case for neovim editor tabs"
```

---

### Task 2: Persistence — Add editor tab serialization and restore

**Files:**
- Modify: `Tempest/Session/SessionStateManager.swift:17-53` (PaneTabKindState, PaneTabState)
- Modify: `Tempest/Session/SessionStateManager.swift:200-256` (snapshot function)
- Test: `TempestTests/Session/SessionStateManagerTests.swift`

- [ ] **Step 1: Write the failing test for editor tab persistence**

Add to `TempestTests/Session/SessionStateManagerTests.swift`:

```swift
func testEditorTabStatePersistence() throws {
    let tab = PaneTabState(
        kind: .editor,
        label: "main.swift",
        sessionID: nil,
        editorFilePath: "/Users/test/repo/main.swift"
    )
    let data = try JSONEncoder().encode(tab)
    let decoded = try JSONDecoder().decode(PaneTabState.self, from: data)
    XCTAssertEqual(decoded.kind, .editor)
    XCTAssertEqual(decoded.editorFilePath, "/Users/test/repo/main.swift")
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests/testEditorTabStatePersistence 2>&1 | tail -20`
Expected: FAIL — `editor` case and `editorFilePath` don't exist yet.

- [ ] **Step 3: Add `case editor` to `PaneTabKindState`**

In `SessionStateManager.swift`, update the enum:

```swift
enum PaneTabKindState: String, Codable {
    case claude
    case shell
    case historyViewer
    case browser
    case markdownViewer
    case editor
}
```

- [ ] **Step 4: Add `editorFilePath` to `PaneTabState`**

In `SessionStateManager.swift`, update `PaneTabState`:

```swift
struct PaneTabState: Codable {
    let kind: PaneTabKindState
    let label: String
    let sessionID: String?
    let historyViewerState: HistoryViewerTabState?
    let browserURL: String?
    let markdownViewerState: MarkdownViewerTabState?
    let editorFilePath: String?

    init(kind: PaneTabKindState, label: String, sessionID: String?,
         historyViewerState: HistoryViewerTabState? = nil,
         browserURL: String? = nil,
         markdownViewerState: MarkdownViewerTabState? = nil,
         editorFilePath: String? = nil) {
        self.kind = kind
        self.label = label
        self.sessionID = sessionID
        self.historyViewerState = historyViewerState
        self.browserURL = browserURL
        self.markdownViewerState = markdownViewerState
        self.editorFilePath = editorFilePath
    }
}
```

- [ ] **Step 5: Add `.editor` branch to snapshot function**

In `SessionStateManager.swift`, in the `snapshot` function's `switch tab.kind` block (around line 205-211), add the editor case:

```swift
case .claude: kind = .claude
case .shell: kind = .shell
case .historyViewer: kind = .historyViewer
case .browser: kind = .browser
case .markdownViewer: kind = .markdownViewer
case .editor: kind = .editor
```

Then add the early return for editor tabs, after the `.markdownViewer` block (around line 229):

```swift
if tab.kind == .editor {
    return PaneTabState(
        kind: kind,
        label: tab.label,
        sessionID: nil,
        editorFilePath: tab.markdownFilePath
    )
}
```

- [ ] **Step 6: Write snapshot test for editor tabs**

Add to `SessionStateManagerTests.swift`:

```swift
func testSnapshotEditorTab() {
    let tab = PaneTab(terminalState: nil, kind: .editor, label: "main.swift", markdownFilePath: "/tmp/main.swift")
    let pane = Pane(tabs: [tab], selectedTabID: tab.id)
    let node = PaneNode.leaf(pane)

    let snapshot = SessionStateManager.snapshot(node: node, workspacePath: "/tmp")

    if case .leaf(let paneState) = snapshot {
        XCTAssertEqual(paneState.tabs.count, 1)
        XCTAssertEqual(paneState.tabs[0].kind, .editor)
        XCTAssertEqual(paneState.tabs[0].editorFilePath, "/tmp/main.swift")
    } else {
        XCTFail("Expected leaf")
    }
}
```

- [ ] **Step 7: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 8: Commit**

```bash
jj commit -m "Add editor tab persistence: PaneTabKindState.editor, editorFilePath, snapshot"
```

---

### Task 3: FileFinder — Replace MarkdownFileFinder

**Files:**
- Create: `Tempest/FilePalette/FileFinder.swift`
- Delete: `Tempest/MarkdownViewer/MarkdownFileFinder.swift`
- Modify: `TempestTests/MarkdownViewer/MarkdownFileFinderTests.swift` → rename to `TempestTests/FilePalette/FileFinderTests.swift`

- [ ] **Step 1: Update existing tests to match new class name and behavior**

Create `TempestTests/FilePalette/FileFinderTests.swift` (replacing `MarkdownFileFinderTests.swift`):

```swift
import XCTest
@testable import Tempest

final class FileFinderTests: XCTestCase {

    func testFallbackFindsAllFiles() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try "# README".write(to: tempDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let subDir = tempDir.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try "# Guide".write(to: subDir.appendingPathComponent("guide.md"), atomically: true, encoding: .utf8)
        try "code".write(to: tempDir.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)

        let finder = FileFinder(workspacePath: tempDir)
        let files = await finder.findFiles()

        XCTAssertEqual(files.count, 3)
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("README.md") }))
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("guide.md") }))
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("main.swift") }))
    }

    func testFallbackExcludesNodeModules() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try "# README".write(to: tempDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let nodeModules = tempDir.appendingPathComponent("node_modules/pkg")
        try FileManager.default.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        try "# Package".write(to: nodeModules.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        let finder = FileFinder(workspacePath: tempDir)
        let files = await finder.findFiles()

        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(files[0].hasSuffix("README.md"))
        XCTAssertFalse(files[0].contains("node_modules"))
    }

    func testFilterMatchesFilename() {
        let files = ["/repo/README.md", "/repo/docs/guide.md", "/repo/main.swift"]
        let filtered = FileFinder.filter(files: files, query: "guide")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertTrue(filtered[0].hasSuffix("guide.md"))
    }

    func testFilterByExtension() {
        let files = ["/repo/README.md", "/repo/docs/guide.md", "/repo/main.swift"]
        let filtered = FileFinder.filter(files: files, query: ".md")
        XCTAssertEqual(filtered.count, 2)
    }

    func testFilterEmptyQueryReturnsAll() {
        let files = ["/repo/README.md", "/repo/main.swift"]
        let filtered = FileFinder.filter(files: files, query: "")
        XCTAssertEqual(filtered.count, 2)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/FileFinderTests 2>&1 | tail -20`
Expected: FAIL — `FileFinder` doesn't exist yet.

- [ ] **Step 3: Create `Tempest/FilePalette/FileFinder.swift`**

```swift
import Foundation

final class FileFinder: Sendable {
    let workspacePath: URL

    init(workspacePath: URL) {
        self.workspacePath = workspacePath
    }

    func findFiles() async -> [String] {
        if let vcsFiles = await findViaVCS() {
            return vcsFiles
        }
        return findViaDirectoryScan()
    }

    private func findViaVCS() async -> [String]? {
        let jjDir = workspacePath.appendingPathComponent(".jj")
        if FileManager.default.fileExists(atPath: jjDir.path) {
            if let files = runCommand("jj", args: ["file", "list"], in: workspacePath) {
                return files.map { workspacePath.appendingPathComponent($0).path }
            }
        }

        let gitDir = workspacePath.appendingPathComponent(".git")
        if FileManager.default.fileExists(atPath: gitDir.path) {
            if let files = runCommand("git", args: ["ls-files"], in: workspacePath) {
                return files.map { workspacePath.appendingPathComponent($0).path }
            }
        }

        return nil
    }

    private func runCommand(_ command: String, args: [String], in directory: URL) -> [String]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + args
        process.currentDirectoryURL = directory

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard let output = String(data: data, encoding: .utf8) else { return nil }
            return output.components(separatedBy: "\n").filter { !$0.isEmpty }
        } catch {
            return nil
        }
    }

    private func findViaDirectoryScan() -> [String] {
        let excludedDirs: Set<String> = ["node_modules", ".build", ".git", ".jj", ".svn", "Pods", "DerivedData"]
        var results: [String] = []

        let enumerator = FileManager.default.enumerator(
            at: workspacePath,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        while let url = enumerator?.nextObject() as? URL {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if excludedDirs.contains(url.lastPathComponent) {
                    enumerator?.skipDescendants()
                    continue
                }
            } else {
                results.append(url.path)
            }
        }

        return results
    }

    static func filter(files: [String], query: String) -> [String] {
        guard !query.isEmpty else { return files }
        let lowered = query.lowercased()
        return files.filter { path in
            path.lowercased().contains(lowered)
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/FileFinderTests 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 5: Delete the old test file only**

Delete `TempestTests/MarkdownViewer/MarkdownFileFinderTests.swift` (the old tests are replaced by `FileFinderTests.swift` above).

Do NOT delete `Tempest/MarkdownViewer/MarkdownFileFinder.swift` yet — `MarkdownQuickOpenView.swift` still references it. Both old files are deleted together in Task 4.

- [ ] **Step 6: Build to verify no broken references**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: Build succeeds — `MarkdownFileFinder.swift` still exists for `MarkdownQuickOpenView`, and the new `FileFinder` compiles.

- [ ] **Step 7: Commit**

```bash
jj commit -m "Add FileFinder — finds all files in workspace"
```

---

### Task 4: FileQuickOpenView — Replace MarkdownQuickOpenView

**Files:**
- Create: `Tempest/FilePalette/FileQuickOpenView.swift`
- Delete: `Tempest/MarkdownViewer/MarkdownQuickOpenView.swift`

- [ ] **Step 1: Create `Tempest/FilePalette/FileQuickOpenView.swift`**

Copy `MarkdownQuickOpenView.swift` to the new location, then make these changes:
- Rename `MarkdownQuickOpenView` → `FileQuickOpenView`
- Change `MarkdownFileFinder` → `FileFinder`
- Change `findMarkdownFiles()` → `findFiles()`
- Change search placeholder: `"Search markdown files..."` → `"Search files..."`
- Change empty state: `"No markdown files found"` → `"No files found"`

```swift
import SwiftUI

struct FileQuickOpenView: View {
    let workspacePath: URL
    let onOpenInTab: (String) -> Void
    let onOpenInPane: (String) -> Void
    let onDismiss: () -> Void

    @State private var searchQuery: String = ""
    @State private var allFiles: [String] = []
    @State private var isLoading: Bool = true
    @State private var selectedIndex: Int = 0

    private var filteredFiles: [String] {
        FileFinder.filter(files: allFiles, query: searchQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search files...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .onSubmit {
                        openSelected(inPane: false)
                    }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05))

            Divider()

            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredFiles.isEmpty {
                Text("No files found")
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
        let finder = FileFinder(workspacePath: workspacePath)
        Task {
            let files = await finder.findFiles()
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
```

- [ ] **Step 2: Delete old files**

Delete both:
- `Tempest/MarkdownViewer/MarkdownQuickOpenView.swift`
- `Tempest/MarkdownViewer/MarkdownFileFinder.swift`

- [ ] **Step 3: Build to verify**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: Build fails — `WorkspaceDetailView` still references `MarkdownQuickOpenView`. This is expected and fixed in Task 6.

- [ ] **Step 4: Commit**

```bash
jj commit -m "Replace MarkdownQuickOpenView with FileQuickOpenView, delete old markdown palette files"
```

---

### Task 5: SessionManager — Add createEditorSession

**Files:**
- Modify: `Tempest/Session/SessionManager.swift`
- Test: `TempestTests/Session/SessionManagerTests.swift`

- [ ] **Step 1: Write failing test for editor command string**

Add to `SessionManagerTests.swift`:

```swift
func testBuildEditorCommand() {
    let config = AppConfig()
    let sm = SessionManager(config: config)
    let cmd = sm.buildEditorCommand(filePath: "/Users/test/repo/main.swift")
    XCTAssertEqual(cmd, "nvim '/Users/test/repo/main.swift'")
}

func testBuildEditorCommandEscapesSingleQuotes() {
    let config = AppConfig()
    let sm = SessionManager(config: config)
    let cmd = sm.buildEditorCommand(filePath: "/Users/test/it's a file.swift")
    XCTAssertEqual(cmd, "nvim '/Users/test/it'\\''s a file.swift'")
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionManagerTests/testBuildEditorCommand 2>&1 | tail -20`
Expected: FAIL — `buildEditorCommand` doesn't exist.

- [ ] **Step 3: Add `buildEditorCommand` and `createEditorSession` to SessionManager**

Add to `SessionManager.swift`, in the `// MARK: - Internal (testable)` section:

```swift
nonisolated func buildEditorCommand(filePath: String) -> String {
    let escaped = filePath.replacingOccurrences(of: "'", with: "'\\''")
    return "nvim '\(escaped)'"
}
```

Add the public method after `createShellSession`:

```swift
/// Create a TerminalViewState for editing a file in neovim.
/// Uses makeTerminalState to wrap in a login shell with exec.
func createEditorSession(file: String, in workspacePath: URL) -> TerminalViewState {
    let command = buildEditorCommand(filePath: file)
    return makeTerminalState(command: command, workingDirectory: workspacePath.path)
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionManagerTests 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 5: Commit**

```bash
jj commit -m "Add createEditorSession to SessionManager — launches nvim for file editing"
```

---

### Task 6: WorkspaceDetailView — Wire up universal file palette

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift`
- Modify: `Tempest/TempestApp.swift`

This is the largest task. It rewires the notification, keyboard shortcut, sheet, toolbar, pane tree view callbacks, and adds the file-type dispatch logic.

- [ ] **Step 1: Update notification name in TempestApp.swift**

In `TempestApp.swift`, change line 20:

```swift
// Old:
static let markdownOpenRequested = Notification.Name("markdownOpenRequested")
// New:
static let fileOpenRequested = Notification.Name("fileOpenRequested")
```

Change lines 202-205 (keyboard shortcut):

```swift
// Old:
Button("Open Markdown") {
    NotificationCenter.default.post(name: .markdownOpenRequested, object: nil)
}
.keyboardShortcut("m", modifiers: [.command, .shift])

// New:
Button("Open File") {
    NotificationCenter.default.post(name: .fileOpenRequested, object: nil)
}
.keyboardShortcut("p")
```

- [ ] **Step 2: Update WorkspaceDetailView state and notification receiver**

In `WorkspaceDetailView.swift`:

Rename state variable (line 25):
```swift
// Old:
@State private var showMarkdownQuickOpen = false
// New:
@State private var showFileQuickOpen = false
```

Update notification receiver (lines 110-113):
```swift
// Old:
.onReceive(NotificationCenter.default.publisher(for: .markdownOpenRequested)) { _ in
    guard isSelected else { return }
    showMarkdownQuickOpen = true
}
// New:
.onReceive(NotificationCenter.default.publisher(for: .fileOpenRequested)) { _ in
    guard isSelected else { return }
    showFileQuickOpen = true
}
```

- [ ] **Step 3: Add `addEditorTab` and `splitWithEditor` methods**

Add to `WorkspaceDetailView.swift`, near the existing `addMarkdownTab`/`splitWithMarkdown` methods:

```swift
private func addEditorTab(filePath: String) {
    guard let sm = sessionManager else { return }
    let fileName = (filePath as NSString).lastPathComponent
    let state = sm.createEditorSession(file: filePath, in: workspace.path)
    let tab = PaneTab(terminalState: state, kind: .editor, label: fileName, markdownFilePath: filePath)

    state.onClose = { [tabID = tab.id] _ in
        markTabExited(tabID)
    }

    addTabToFocusedPane(tab)
    syncPaneStateToManager()
}

private func splitWithEditor(filePath: String) {
    guard let sm = sessionManager else { return }
    let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
    guard let afterID = focusedID else { return }

    if isMaximized {
        isMaximized = false
        maximizedPaneID = nil
    }

    let fileName = (filePath as NSString).lastPathComponent
    let state = sm.createEditorSession(file: filePath, in: workspace.path)
    let tab = PaneTab(terminalState: state, kind: .editor, label: fileName, markdownFilePath: filePath)

    state.onClose = { [tabID = tab.id] _ in
        markTabExited(tabID)
    }

    let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

    if let node = rootNode {
        rootNode = node.addingPane(newPane, after: afterID)
    } else {
        rootNode = .leaf(newPane)
    }
    focusedPaneID = newPane.id
    syncPaneStateToManager()
}
```

- [ ] **Step 4: Add file-type dispatch helper**

Add a private helper near the new methods:

```swift
private func openFileInTab(_ filePath: String) {
    if filePath.hasSuffix(".md") {
        addMarkdownTab(filePath: filePath)
    } else {
        addEditorTab(filePath: filePath)
    }
}

private func openFileInPane(_ filePath: String) {
    if filePath.hasSuffix(".md") {
        splitWithMarkdown(filePath: filePath)
    } else {
        splitWithEditor(filePath: filePath)
    }
}
```

- [ ] **Step 5: Update sheet to use FileQuickOpenView with dispatch**

Replace the `.sheet` block (lines 234-249):

```swift
// Old:
.sheet(isPresented: $showMarkdownQuickOpen) {
    MarkdownQuickOpenView(
        workspacePath: workspace.path,
        onOpenInTab: { filePath in
            showMarkdownQuickOpen = false
            addMarkdownTab(filePath: filePath)
        },
        onOpenInPane: { filePath in
            showMarkdownQuickOpen = false
            splitWithMarkdown(filePath: filePath)
        },
        onDismiss: {
            showMarkdownQuickOpen = false
        }
    )
}

// New:
.sheet(isPresented: $showFileQuickOpen) {
    FileQuickOpenView(
        workspacePath: workspace.path,
        onOpenInTab: { filePath in
            showFileQuickOpen = false
            openFileInTab(filePath)
        },
        onOpenInPane: { filePath in
            showFileQuickOpen = false
            openFileInPane(filePath)
        },
        onDismiss: {
            showFileQuickOpen = false
        }
    )
}
```

- [ ] **Step 6: Update WorkspaceToolbar — replace markdown callbacks with openFile**

In `WorkspaceToolbar` struct (line 1148), replace `onNewMarkdown` and `onSplitMarkdown` with `onOpenFile`:

```swift
struct WorkspaceToolbar: View {
    let workspace: TempestWorkspace
    let hasPanes: Bool
    let onNewShell: () -> Void
    let onNewClaude: () -> Void
    let onResumeClaude: () -> Void
    let onNewBrowser: () -> Void
    let onNewHistory: () -> Void
    let onOpenFile: () -> Void
    let onSplit: () -> Void
    let onSplitClaude: () -> Void
    let onSplitBrowser: () -> Void
    let onSplitHistory: () -> Void
    let onArchive: () -> Void
    // ... rest of body
```

In the "New" menu, replace `Button("Markdown File") { onNewMarkdown() }` with:
```swift
Button("Open File") { onOpenFile() }
```

In the "Split" menu, remove `Button("Markdown File") { onSplitMarkdown() }`.

- [ ] **Step 7: Update the WorkspaceToolbar call site**

In the `toolbarContent` property (lines 208-222):

```swift
WorkspaceToolbar(
    workspace: workspace,
    hasPanes: rootNode != nil,
    onNewShell: { addShellTab() },
    onNewClaude: { addClaudeTab(resume: false) },
    onResumeClaude: { addClaudeTab(resume: true) },
    onNewBrowser: { addBrowserTab() },
    onNewHistory: { addHistoryTab() },
    onOpenFile: { showFileQuickOpen = true },
    onSplit: { splitFocusedPane() },
    onSplitClaude: { splitWithSession() },
    onSplitBrowser: { splitWithBrowser() },
    onSplitHistory: { splitWithHistory() },
    onArchive: { showArchiveConfirmation = true }
)
```

- [ ] **Step 8: Update PaneTreeView and PaneView — replace onAddMarkdown with onOpenFile**

In `PaneTreeView.swift`, replace `let onAddMarkdown: (UUID) -> Void` with `let onOpenFile: (UUID) -> Void`. Update all references in the file.

In `PaneView.swift`, replace `let onAddMarkdown: () -> Void` with `let onOpenFile: () -> Void`. Update the menu button from `Button("Markdown File") { onAddMarkdown() }` to `Button("Open File") { onOpenFile() }`.

Update the call site in `WorkspaceDetailView.swift` (line 270):
```swift
// Old:
onAddMarkdown: { paneID in showMarkdownQuickOpen = true },
// New:
onOpenFile: { paneID in showFileQuickOpen = true },
```

- [ ] **Step 9: Add editor tab restore logic**

In the `restoreTab` function (around line 989-1001), add the editor case:

```swift
case .editor:
    return restoreEditorTab(state)
```

Add the restore method:

```swift
private func restoreEditorTab(_ state: PaneTabState) -> PaneTab? {
    guard let sm = sessionManager, let filePath = state.editorFilePath else { return nil }
    let termState = sm.createEditorSession(file: filePath, in: workspace.path)
    let tab = PaneTab(terminalState: termState, kind: .editor, label: state.label, markdownFilePath: filePath)
    termState.onClose = { [tabID = tab.id] _ in
        markTabExited(tabID)
    }
    return tab
}
```

- [ ] **Step 10: Build and run all tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All tests PASS, build succeeds.

- [ ] **Step 11: Commit**

```bash
jj commit -m "Wire up universal file palette: Cmd+P, file-type dispatch, editor tab restore"
```

---

### Task 7: Cleanup and verify

**Files:**
- Verify: `Tempest/MarkdownViewer/` directory still contains only viewer files
- Run: `xcodegen generate`

- [ ] **Step 1: Verify MarkdownViewer directory contents**

The `Tempest/MarkdownViewer/` directory should now contain only:
- `MarkdownViewerView.swift`
- `MarkdownWebView.swift`
- `MarkdownHTMLBuilder.swift`
- `MarkdownFileWatcher.swift`
- `Resources/markdown-it.min.js`

The `MarkdownFileFinder.swift` and `MarkdownQuickOpenView.swift` should be gone.

- [ ] **Step 2: Verify FilePalette directory contents**

The `Tempest/FilePalette/` directory should contain:
- `FileFinder.swift`
- `FileQuickOpenView.swift`

- [ ] **Step 3: Run xcodegen generate**

Run: `xcodegen generate`
Expected: Success.

- [ ] **Step 4: Full build and test**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All tests PASS.

- [ ] **Step 5: Manual smoke test**

1. Launch the app
2. Press `Cmd+P` — file palette should appear showing all files
3. Type `.md` — should filter to markdown files
4. Select a markdown file, press Enter — opens in markdown viewer tab
5. Press `Cmd+P` again, select a `.swift` file, press Enter — opens in neovim tab
6. Quit nvim (`:q`) — tab auto-closes
7. Press `Cmd+P`, select any file, press Right arrow — opens in new split pane

- [ ] **Step 6: Commit**

```bash
jj commit -m "Cleanup: verify file structure and regenerate Xcode project"
```
