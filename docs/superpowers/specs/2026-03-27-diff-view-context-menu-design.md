# Diff View Context Menu — Open in Neovim

**Date:** 2026-03-27

## Summary

Add right-click context menus to the Diff View so users can open files in Neovim in a new pane on the far right. Two entry points:

1. **File list** — right-click a file row → "Open in Neovim" (opens at line 1)
2. **Diff content** — right-click inside the rendered diff → "Open in Neovim at Line X" (opens at the new-file line number under the cursor)

## Architecture

### Component Changes

#### 1. `SessionManager.buildEditorCommand` — line number support

Add an optional `line` parameter:

```swift
nonisolated func buildEditorCommand(filePath: String, line: Int? = nil) -> String {
    let escaped = filePath.replacingOccurrences(of: "'", with: "'\\''")
    if let line {
        return "nvim +\(line) '\(escaped)'"
    }
    return "nvim '\(escaped)'"
}
```

Add a corresponding `createEditorSession` overload:

```swift
func createEditorSession(file: String, line: Int? = nil, in workspacePath: URL) -> TerminalViewState {
    let command = buildEditorCommand(filePath: file, line: line)
    return makeTerminalState(command: command, workingDirectory: workspacePath.path)
}
```

#### 2. `WorkspaceDetailView` — new method + callback threading

Add a `splitWithEditorFarRight` method that always places the new pane after the rightmost pane (using `rootNode.allPanes.last` as anchor instead of the focused pane):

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

Pass this as a callback into `DiffView`:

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

#### 3. `DiffView` — accept and forward callback

Add a new property:

```swift
var onOpenInEditor: ((String, Int?) -> Void)?
```

Forward to `FileTreeView` and to the renderer view.

#### 4. `FileTreeView` / `FileRowView` — context menu on file rows

Add a callback `onOpenInEditor: ((String) -> Void)?` to both views. Attach `.contextMenu` to `FileRowView`:

```swift
.contextMenu {
    Button("Open in Neovim") {
        onOpenInEditor?(file.path)
    }
}
```

#### 5. `WebDiffRenderer` / `WebDiffView` — JS-to-Swift bridge for line numbers

This is the most involved piece. Three parts:

**a) JavaScript context menu handler** — added to the HTML template in `buildHTML`:

```javascript
document.addEventListener('contextmenu', function(e) {
    e.preventDefault();
    // Walk up from click target to find the table row with line number
    let el = e.target;
    let lineNum = null;
    while (el && el !== document.body) {
        // Check for new-file line number (d2h uses different classes for
        // unified vs side-by-side, but the new-file number is always in
        // a specific position)
        const lineEl = el.closest('tr')?.querySelector(
            '.d2h-code-side-linenumber:last-of-type, .d2h-code-linenumber'
        );
        if (lineEl) {
            const num = parseInt(lineEl.textContent.trim(), 10);
            if (!isNaN(num)) { lineNum = num; break; }
        }
        el = el.parentElement;
    }
    window.webkit.messageHandlers.contextMenu.postMessage({
        line: lineNum,
        x: e.clientX,
        y: e.clientY
    });
});
```

**b) WKScriptMessageHandler** — In the `WebDiffView` Coordinator, handle the message by showing an `NSMenu`:

```swift
class Coordinator: NSObject, WKScriptMessageHandler {
    var filePath: String
    var onOpenAtLine: ((Int?) -> Void)?

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let line = body["line"] as? Int

        let menu = NSMenu()
        let title = line != nil ? "Open in Neovim at Line \(line!)" : "Open in Neovim"
        let item = NSMenuItem(title: title, action: #selector(openInEditor), keyEquivalent: "")
        item.representedObject = line
        item.target = self
        menu.addItem(item)

        // Show at mouse location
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
```

**c) Wire up the message handler** in `makeNSView`:

```swift
let handler = context.coordinator
config.userContentController.add(handler, name: "contextMenu")
```

**d) Thread the callback** — `WebDiffRenderer.makeView` and `WebDiffView` accept an `onOpenAtLine` callback. `DiffView` connects it to `onOpenInEditor` with the file path:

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

### File paths in the diff are relative

`FileDiff.path` stores paths relative to the workspace root (e.g., `Tempest/Views/Foo.swift`). The `createEditorSession` call already receives `workspace.path` as the working directory, so `nvim` will resolve relative paths correctly.

## Files Modified

| File | Change |
|------|--------|
| `SessionManager.swift` | Add `line` parameter to `buildEditorCommand` and `createEditorSession` |
| `WorkspaceDetailView.swift` | Add `splitWithEditorFarRight`, pass callback to `DiffView` |
| `DiffView.swift` | Accept `onOpenInEditor` callback, forward to children |
| `FileTreeView.swift` | Accept `onOpenInEditor` callback, add `.contextMenu` to `FileRowView` |
| `WebDiffRenderer.swift` | Accept callback, add JS context menu handler, add `WKScriptMessageHandler` Coordinator |
| `DiffRendering` protocol | Update `makeView` signature to include callback |

## Testing

- Right-click file in file list → "Open in Neovim" → opens file in far-right pane
- Right-click diff content on a line → "Open in Neovim at Line 42" → opens at correct line
- Right-click on context line (unchanged) → still shows correct new-file line number
- Right-click on deleted line → shows menu without line number (or nearest new-file line)
- Works in both unified and side-by-side diff modes
- `buildEditorCommand` unit test: verify `nvim +42 'file'` format
