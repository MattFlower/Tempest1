# Universal File Palette

Replace the markdown-only quick open palette with a universal file palette that opens any file. Markdown files open in the existing markdown viewer; all other files open in a neovim editor tab that auto-closes on exit.

## Keyboard Shortcut

`Cmd+P` replaces `Cmd+Shift+M`. Menu label: "Open File".

## Data Model

### PaneTabKind

Add `.editor` case for neovim editor tabs:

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

### PaneTab

No new properties. Editor tabs reuse the existing `markdownFilePath: String?` field to store the file being edited.

### SessionStateManager

Add `case editor` to `PaneTabKindState` for serialization.

**Persistence**: Add `editorFilePath: String?` to `PaneTabState` to store the file path for editor tabs during serialization.

**Snapshot** (`snapshot` function): Add a `case .editor` branch that serializes with `kind: .editor` and populates `editorFilePath` from `tab.markdownFilePath`.

**Restore** (`restoreTab` in WorkspaceDetailView): Add a `case .editor` branch that calls `sessionManager.createEditorSession(file:in:)` and creates a `.editor` tab, same as `addEditorTab` but targeting a specific pane during restore.

## FileFinder

Replaces `MarkdownFileFinder`. Same class structure, two changes:

- **VCS path** (`jj file list` / `git ls-files`): returns all tracked files instead of filtering to `.md`.
- **Directory scan fallback**: returns all files instead of filtering to `.md`. Same exclusion set: `node_modules`, `.build`, `.git`, `.jj`, `.svn`, `Pods`, `DerivedData`.

The `filter(files:query:)` static method is unchanged — case-insensitive `contains` match. Typing `.md` filters to markdown files, `.swift` to Swift files, etc.

**File**: `MarkdownViewer/MarkdownFileFinder.swift` → `FilePalette/FileFinder.swift` (new directory since it's no longer markdown-specific)

## FileQuickOpenView

Replaces `MarkdownQuickOpenView`. Changes:

- Search placeholder: "Search files..."
- Empty state: "No files found"
- Uses `FileFinder` instead of `MarkdownFileFinder`
- Callbacks unchanged: `onOpenInTab(String)`, `onOpenInPane(String)`, `onDismiss()`
- Same keyboard navigation: up/down arrows, Enter to open in tab, Right arrow to open in pane, Escape to close
- Same hint bar, same layout, same `.sheet` presentation
- File icon: `doc.text` for all files

The palette does not know about file types. The caller handles dispatch.

**File**: `MarkdownViewer/MarkdownQuickOpenView.swift` → `FilePalette/FileQuickOpenView.swift`

## Neovim Editor Sessions

New method on `SessionManager`:

```swift
func createEditorSession(file: String, in workspacePath: URL) -> TerminalViewState
```

- Runs `nvim <file>` wrapped in a login shell: `/bin/zsh -lic 'exec nvim <escaped-file>'`
- File path is shell-escaped for safety
- Same terminal config as other sessions (font, term type)

### Auto-close behavior

When nvim exits, `onClose` fires. Editor tabs use the same `onClose` → `markTabExited` → `closeTab` pattern as shell and claude tabs — the tab is removed from the pane automatically.

## WorkspaceDetailView Wiring

### State and notification renames

- `showMarkdownQuickOpen` → `showFileQuickOpen`
- `.markdownOpenRequested` → `.fileOpenRequested`

### File-type dispatch

The `onOpenInTab` and `onOpenInPane` callbacks check the file extension:

- `.md` → `addMarkdownTab(filePath:)` (existing method, unchanged)
- Everything else → `addEditorTab(filePath:)` (new method)

### New methods

- `addEditorTab(filePath:)` — creates a `TerminalViewState` via `sessionManager.createEditorSession(file:in:)`, builds a `PaneTab(kind: .editor, label: filename, markdownFilePath: filePath)`, sets `onClose` to auto-remove the tab, adds to focused pane.
- `splitWithEditor(filePath:)` — same but creates a new split pane.

### Menu changes

Markdown-specific menu items (`onNewMarkdown`, `onSplitMarkdown`) are replaced with generic "Open File" that shows the palette.

## PaneView

No changes needed. Editor tabs always have a non-nil `terminalState` and render through the existing `TerminalFocusWrapper` → `TempestTerminalView` path, same as `.claude` and `.shell` tabs.

## Unchanged Files

These files are not modified:

- `MarkdownViewerView.swift` — renders open markdown files
- `MarkdownWebView.swift` — WKWebView wrapper for markdown
- `MarkdownHTMLBuilder.swift` — markdown-to-HTML conversion
- `MarkdownFileWatcher.swift` — watches open markdown files for changes
- `markdown-it.min.js` — markdown parsing library

## Cleanup

- Delete `MarkdownFileFinder.swift` and `MarkdownQuickOpenView.swift` (replaced by renamed files)
- Remove `.markdownOpenRequested` notification, add `.fileOpenRequested`
- Remove `Cmd+Shift+M` shortcut, add `Cmd+P`
- Update `project.yml` if it references old filenames
- Run `xcodegen generate`
