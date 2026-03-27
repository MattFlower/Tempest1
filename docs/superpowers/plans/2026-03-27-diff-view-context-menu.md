# Diff View Context Menu Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add right-click context menus to the Diff View's file list and diff content that open the file in Neovim in a new pane on the far right, optionally at a specific line number.

**Architecture:** Bottom-up approach — first add line number support to SessionManager, then add the far-right split method to WorkspaceDetailView, then wire callbacks through DiffView/FileTreeView, and finally add the JS-to-Swift bridge in WebDiffRenderer for line-number extraction.

**Tech Stack:** Swift, SwiftUI, WKWebView, WKScriptMessageHandler, NSMenu, diff2html.js

**Spec:** `docs/superpowers/specs/2026-03-27-diff-view-context-menu-design.md`

---

### Task 1: Add line number support to SessionManager

**Files:**
- Modify: `Tempest/Session/SessionManager.swift:37-41` (createEditorSession)
- Modify: `Tempest/Session/SessionManager.swift:59-62` (buildEditorCommand)
- Modify: `TempestTests/Session/SessionManagerTests.swift:102-114` (add new test)

- [ ] **Step 1: Write the failing test for line number support**

Add to `TempestTests/Session/SessionManagerTests.swift` after `testBuildEditorCommandEscapesSingleQuotes` (line 114):

```swift
func testBuildEditorCommandWithLineNumber() {
    let config = AppConfig()
    let sm = SessionManager(config: config)
    let cmd = sm.buildEditorCommand(filePath: "/Users/test/repo/main.swift", line: 42)
    XCTAssertEqual(cmd, "nvim +42 '/Users/test/repo/main.swift'")
}

func testBuildEditorCommandWithNilLineNumber() {
    let config = AppConfig()
    let sm = SessionManager(config: config)
    let cmd = sm.buildEditorCommand(filePath: "/Users/test/repo/main.swift", line: nil)
    XCTAssertEqual(cmd, "nvim '/Users/test/repo/main.swift'")
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -only-testing TempestTests/SessionManagerTests/testBuildEditorCommandWithLineNumber -quiet 2>&1 | tail -5`
Expected: compilation error — `buildEditorCommand` doesn't accept `line` parameter yet.

- [ ] **Step 3: Add line parameter to buildEditorCommand and createEditorSession**

In `Tempest/Session/SessionManager.swift`, replace the existing `buildEditorCommand` (line 59-62):

```swift
nonisolated func buildEditorCommand(filePath: String, line: Int? = nil) -> String {
    let escaped = filePath.replacingOccurrences(of: "'", with: "'\\''")
    if let line {
        return "nvim +\(line) '\(escaped)'"
    }
    return "nvim '\(escaped)'"
}
```

Replace the existing `createEditorSession` (line 37-40):

```swift
func createEditorSession(file: String, line: Int? = nil, in workspacePath: URL) -> TerminalViewState {
    let command = buildEditorCommand(filePath: file, line: line)
    return makeTerminalState(command: command, workingDirectory: workspacePath.path)
}
```

- [ ] **Step 4: Run all SessionManager tests to verify they pass**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -only-testing TempestTests/SessionManagerTests -quiet 2>&1 | tail -10`
Expected: all tests PASS (existing tests still pass since `line` defaults to `nil`).

- [ ] **Step 5: Commit**

```bash
jj new -m "feat: add line number support to SessionManager.buildEditorCommand"
```

---

### Task 2: Add splitWithEditorFarRight to WorkspaceDetailView

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift:961-989` (add new method after splitWithEditor)

- [ ] **Step 1: Add splitWithEditorFarRight method**

In `Tempest/Views/WorkspaceDetailView.swift`, add after `splitWithEditor` (after line 989):

```swift
private func splitWithEditorFarRight(filePath: String, line: Int? = nil) {
    guard let sm = sessionManager else { return }
    guard let node = rootNode else { return }

    if isMaximized {
        isMaximized = false
        maximizedPaneID = nil
    }

    let fileName = (filePath as NSString).lastPathComponent
    let state = sm.createEditorSession(file: filePath, line: line, in: workspace.path)
    let tab = PaneTab(terminalState: state, kind: .editor, label: fileName, markdownFilePath: filePath)

    state.onClose = { [tabID = tab.id] _ in
        markTabExited(tabID)
    }
    wireTerminalURLHandler(state)

    let newPane = Pane(tabs: [tab], selectedTabID: tab.id)
    let lastPaneID = node.allPanes.last!.id
    rootNode = node.addingPane(newPane, after: lastPaneID)
    focusedPaneID = newPane.id
    syncPaneStateToManager()
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest -quiet 2>&1 | tail -5`
Expected: BUILD SUCCEEDED (method exists but isn't called yet — that's fine).

- [ ] **Step 3: Commit**

```bash
jj new -m "feat: add splitWithEditorFarRight for opening editors on far right pane"
```

---

### Task 3: Thread onOpenInEditor callback through DiffView

**Files:**
- Modify: `Tempest/DiffView/Views/DiffView.swift:3-8` (add callback property)
- Modify: `Tempest/DiffView/Views/DiffView.swift:75` (pass callback to renderer)
- Modify: `Tempest/Views/WorkspaceDetailView.swift:386-391` (pass callback when creating DiffView)

- [ ] **Step 1: Add onOpenInEditor property to DiffView**

In `Tempest/DiffView/Views/DiffView.swift`, add after the `renderer` property (line 8):

```swift
var onOpenInEditor: ((String, Int?) -> Void)?
```

- [ ] **Step 2: Pass callback to DiffView from WorkspaceDetailView**

In `Tempest/Views/WorkspaceDetailView.swift`, replace the `DiffView(` call (lines 386-391):

```swift
DiffView(
    workspace: workspace,
    diffProvider: diffProvider,
    aiContextProvider: aiProvider,
    renderer: WebDiffRenderer(),
    onOpenInEditor: { filePath, line in
        splitWithEditorFarRight(filePath: filePath, line: line)
    }
)
```

- [ ] **Step 3: Build to verify compilation**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest -quiet 2>&1 | tail -5`
Expected: BUILD SUCCEEDED.

- [ ] **Step 4: Commit**

```bash
jj new -m "feat: thread onOpenInEditor callback through DiffView"
```

---

### Task 4: Add context menu to FileTreeView

**Files:**
- Modify: `Tempest/DiffView/Views/FileTreeView.swift:3-7` (add callback to FileTreeView)
- Modify: `Tempest/DiffView/Views/FileTreeView.swift:48-57` (pass callback to FileRowView)
- Modify: `Tempest/DiffView/Views/FileTreeView.swift:90-93` (add callback to FileRowView)
- Modify: `Tempest/DiffView/Views/FileTreeView.swift:95-127` (add .contextMenu)
- Modify: `Tempest/DiffView/Views/DiffView.swift:45-50` (pass callback to FileTreeView)

- [ ] **Step 1: Add onOpenInEditor callback to FileTreeView**

In `Tempest/DiffView/Views/FileTreeView.swift`, add after the `aiContextPaths` property (line 7):

```swift
var onOpenInEditor: ((String) -> Void)?
```

- [ ] **Step 2: Add onOpenInEditor callback to FileRowView**

In `Tempest/DiffView/Views/FileTreeView.swift`, add after `hasAIContext` property in `FileRowView` (line 93):

```swift
var onOpenInEditor: ((String) -> Void)?
```

- [ ] **Step 3: Pass callback from FileTreeView to FileRowView**

In `FileTreeView`, update the `FileRowView` instantiation (around line 49-53):

```swift
FileRowView(
    file: file,
    isSelected: selectedFilePath == file.path,
    hasAIContext: aiContextPaths.contains(file.path),
    onOpenInEditor: onOpenInEditor
)
```

- [ ] **Step 4: Add .contextMenu to FileRowView**

In `FileRowView`, add `.contextMenu` after `.contentShape(Rectangle())` (line 126), before the closing `}` of `body`:

```swift
.contextMenu {
    Button("Open in Neovim") {
        onOpenInEditor?(file.path)
    }
}
```

- [ ] **Step 5: Pass callback from DiffView to FileTreeView**

In `Tempest/DiffView/Views/DiffView.swift`, update the `FileTreeView` call (around line 45-50):

```swift
FileTreeView(
    files: diffSet.files,
    selectedFilePath: $selectedFilePath,
    diffScope: $diffScope,
    aiContextPaths: aiContextPaths,
    onOpenInEditor: { filePath in
        onOpenInEditor?(filePath, nil)
    }
)
```

- [ ] **Step 6: Build and manually test**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest -quiet 2>&1 | tail -5`
Expected: BUILD SUCCEEDED.

Manual test: Run the app, go to Diff View, right-click a file in the file list. You should see "Open in Neovim" in the context menu. Clicking it should open the file in a new pane on the far right.

- [ ] **Step 7: Commit**

```bash
jj new -m "feat: add right-click 'Open in Neovim' context menu to DiffView file list"
```

---

### Task 5: Add JS-to-Swift bridge for diff content context menu

**Files:**
- Modify: `Tempest/DiffView/Rendering/DiffRenderer.swift:5-8` (update protocol)
- Modify: `Tempest/DiffView/Rendering/WebDiffRenderer.swift` (add Coordinator, JS handler, NSMenu)
- Modify: `Tempest/DiffView/Views/DiffView.swift:75` (pass callback to renderer)

This is the most involved task. The WKWebView needs a JavaScript `contextmenu` listener that extracts the new-file line number from the diff2html DOM, posts it to Swift via `WKScriptMessageHandler`, and Swift shows an `NSMenu`.

- [ ] **Step 1: Update the DiffRendering protocol**

In `Tempest/DiffView/Rendering/DiffRenderer.swift`, replace the protocol (lines 5-8):

```swift
protocol DiffRendering: Sendable {
    associatedtype RenderedView: View
    func makeView(fileDiff: FileDiff, rawDiff: String, displayMode: DiffDisplayMode, onOpenAtLine: ((Int?) -> Void)?) -> RenderedView
}
```

- [ ] **Step 2: Update WebDiffRenderer.makeView signature**

In `Tempest/DiffView/Rendering/WebDiffRenderer.swift`, replace the `makeView` method (lines 7-9):

```swift
func makeView(fileDiff: FileDiff, rawDiff: String, displayMode: DiffDisplayMode, onOpenAtLine: ((Int?) -> Void)? = nil) -> some View {
    WebDiffView(rawDiff: rawDiff, filePath: fileDiff.path, displayMode: displayMode, onOpenAtLine: onOpenAtLine)
}
```

- [ ] **Step 3: Add onOpenAtLine property and Coordinator to WebDiffView**

In `Tempest/DiffView/Rendering/WebDiffRenderer.swift`, add the property after `displayMode` (line 16):

```swift
var onOpenAtLine: ((Int?) -> Void)?
```

Add a `Coordinator` class and `makeCoordinator` method before `makeNSView`:

```swift
class Coordinator: NSObject, WKScriptMessageHandler {
    var onOpenAtLine: ((Int?) -> Void)?

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "contextMenu",
              let body = message.body as? [String: Any] else { return }
        let line = body["line"] as? Int

        let menu = NSMenu()
        let title = line != nil ? "Open in Neovim at Line \(line!)" : "Open in Neovim"
        let item = NSMenuItem(title: title, action: #selector(openInEditor(_:)), keyEquivalent: "")
        item.representedObject = line
        item.target = self
        menu.addItem(item)

        if let window = NSApp.keyWindow {
            let mouseLocation = NSEvent.mouseLocation
            let windowPoint = window.convertPoint(fromScreen: mouseLocation)
            menu.popUp(positioning: nil, at: windowPoint, in: window.contentView)
        }
    }

    @objc func openInEditor(_ sender: NSMenuItem) {
        let line = sender.representedObject as? Int
        onOpenAtLine?(line)
    }
}

func makeCoordinator() -> Coordinator {
    let coordinator = Coordinator()
    coordinator.onOpenAtLine = onOpenAtLine
    return coordinator
}
```

- [ ] **Step 4: Register the script message handler in makeNSView**

Replace `makeNSView` (lines 18-25) to register the coordinator as a message handler:

```swift
func makeNSView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.preferences.setValue(true, forKey: "developerExtrasEnabled")
    config.userContentController.add(context.coordinator, name: "contextMenu")
    let webView = WKWebView(frame: .zero, configuration: config)
    webView.setValue(false, forKey: "drawsBackground")
    loadDiff(in: webView)
    return webView
}
```

- [ ] **Step 5: Add JavaScript contextmenu handler to the HTML template**

In `buildHTML`, add the following JavaScript just before the closing `</script>` tag (before line 202), inside the existing `<script>` block after the hljs/scroll logic:

```javascript
// Right-click context menu — extract new-file line number and post to Swift
document.addEventListener('contextmenu', function(e) {
    e.preventDefault();
    let lineNum = null;
    const tr = e.target.closest('tr');
    if (tr) {
        // Side-by-side mode: new-file line number is in the second
        // .d2h-code-side-linenumber cell
        const sideCells = tr.querySelectorAll('.d2h-code-side-linenumber');
        if (sideCells.length >= 2) {
            const num = parseInt(sideCells[1].textContent.trim(), 10);
            if (!isNaN(num)) lineNum = num;
        }
        // Unified mode: line numbers are in a single cell with two values,
        // or we look for the .d2h-code-linenumber with the new-file number
        if (lineNum === null) {
            const unifiedCells = tr.querySelectorAll('.d2h-code-linenumber');
            for (const cell of unifiedCells) {
                // In unified mode, diff2html puts old and new line numbers
                // in the same cell separated by markup. The last number
                // is typically the new-file line.
                const nums = cell.textContent.trim().split(/\s+/);
                for (let i = nums.length - 1; i >= 0; i--) {
                    const n = parseInt(nums[i], 10);
                    if (!isNaN(n)) { lineNum = n; break; }
                }
                if (lineNum !== null) break;
            }
        }
    }
    window.webkit.messageHandlers.contextMenu.postMessage({
        line: lineNum
    });
});
```

- [ ] **Step 6: Update the DiffView renderer call to pass the callback**

In `Tempest/DiffView/Views/DiffView.swift`, replace the `renderer.makeView` call (line 75):

```swift
renderer.makeView(
    fileDiff: selectedFile,
    rawDiff: selectedFile.rawDiff,
    displayMode: displayMode,
    onOpenAtLine: { line in
        onOpenInEditor?(selectedFile.path, line)
    }
)
```

- [ ] **Step 7: Build and manually test**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest -quiet 2>&1 | tail -5`
Expected: BUILD SUCCEEDED.

Manual test:
1. Run the app, go to Diff View
2. Right-click on a line in the diff content
3. Context menu should show "Open in Neovim at Line 42" (with the actual line number)
4. Clicking it should open Neovim at that line in a new pane on the far right
5. Test in both unified and side-by-side modes
6. Right-click on a deleted line (no new-file line number) — should show "Open in Neovim" without a line number

- [ ] **Step 8: Commit**

```bash
jj new -m "feat: add right-click 'Open in Neovim at Line N' to DiffView diff content"
```
