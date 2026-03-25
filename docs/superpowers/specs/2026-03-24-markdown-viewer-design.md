# Markdown Viewer Pane — Design Spec

**Date:** 2026-03-24
**Status:** Draft

## Overview

Add a markdown viewer tab type to Tempest for viewing documents and specifications from the workspace. The viewer renders markdown files with full GFM support, syntax-highlighted code blocks, and Mermaid diagrams. A future phase will add inline text annotation for sending highlighted sections to Claude.

## Goals

- View `.md` files from the current workspace in a rich rendered format
- Open files quickly via a searchable quick-open dialog
- Open as a tab in the current pane or as a new split pane
- Respect system appearance (light/dark mode)
- Detect file changes on disk and offer reload
- Lay architectural groundwork for future text selection/annotation → Claude integration

## Non-Goals (This Phase)

- Editing markdown (read-only viewer)
- Opening files outside the workspace
- Pasting or typing markdown directly
- The full annotation/highlight-to-Claude flow (architecture prep only)

---

## 1. Tab System Integration

### New Tab Kind

Add `.markdownViewer` to the `PaneTabKind` enum alongside `.shell`, `.claude`, `.historyViewer`.

### PaneTab Changes

- Add `markdownFilePath: String?` property to `PaneTab` to track which file is open
- `label` is set to the filename (e.g., "README.md")

### Rendering in PaneView

Follows the `.historyViewer` pattern — rendered only when selected (not kept alive in the background like terminals, since there is no running process state to preserve). Added to the `ZStack` in `PaneView` with a conditional check on `tab.kind == .markdownViewer`.

### Tab Creation Flow

- New "Markdown File" button in the `Menu` (the + button) in `PaneView`
- Triggers the quick-open dialog (Section 2)
- Once a file is selected, creates the tab and sets it as selected

### Session Persistence

- Add `case markdownViewer` to `PaneTabKindState`
- Add `MarkdownViewerTabState: Codable` with `filePath: String`
- On restore, re-open the file from the saved path

### Split Pane Support

Reuses existing split mechanics — user can split and open a markdown file in the new pane, just like splitting for a new shell.

**Implementation tasks:** Task #10

---

## 2. Quick-Open Dialog

### Trigger

- Keyboard shortcut (e.g., Cmd+Shift+M)
- Also accessible from the tab menu's "Markdown File" button

### UI

A SwiftUI sheet/popover with:
- Search text field at the top
- Scrollable results list showing relative file paths
- Hint bar at the bottom: `↵ Open in tab  │  → Open in pane`

### File Discovery

- Recursively scans the workspace directory for `.md` files on open
- Uses `git ls-files '*.md'` (or `jj file list` filtered to `.md`) to discover tracked markdown files, which inherently respects `.gitignore`. Falls back to a simple recursive directory scan with hardcoded exclusions (`node_modules`, `.build`, `.git`) if no VCS is detected.
- Scan happens asynchronously on a background thread
- File list cached per workspace, refreshed each time the dialog opens

### Search Behavior

- Filters as the user types, matching against filename and relative path
- Results sorted by match relevance (filename match > path match)
- Recently opened files boosted to the top

### Open Actions

- **Enter / Click** → opens as a new tab in the current (focused) pane
- **Right arrow (→)** → opens in a new split pane (using existing split mechanics)

**Implementation tasks:** Task #11 (blocked by Task #10)

---

## 3. Markdown Rendering Engine

### Architecture

- `MarkdownViewerView` — SwiftUI view (top-level container)
- `MarkdownWebView` — `NSViewRepresentable` wrapping `WKWebView` (follows `WebDiffView` pattern)
- `MarkdownHTMLBuilder` — builds the full HTML document with embedded markdown source

### JS Libraries (bundled as app resources)

- **markdown-it** — GFM parsing (tables, task lists, strikethrough, footnotes)
- **highlight.js** — syntax-highlighted code blocks. Already bundled in `Tempest/DiffView/Rendering/Resources/`. Move `highlight.min.js` and `highlight-dark.min.css` to a shared location (`Tempest/SharedResources/`) and update both DiffView and MarkdownViewer to load from there via `Bundle.main`.
- **Mermaid** — diagram rendering

### Rendering Flow

1. Read file contents from disk (`String(contentsOf:)`)
2. Pass raw markdown string into the HTML template
3. markdown-it parses and renders to HTML client-side in the web view
4. highlight.js and Mermaid run post-render to enhance code blocks and diagrams

### Theming

- Light and dark CSS via `@media (prefers-color-scheme: dark)` and `@media (prefers-color-scheme: light)`
- WKWebView inherits the system appearance setting, so the media query works automatically
- CSS variables define the color palette for both modes (background, text, code blocks, headings, links, etc.)
- Transparent web view background (`drawsBackground = false`) to blend with app chrome
- Switches automatically when the user changes the system appearance

### Why Client-Side Rendering

- Simpler pipeline — one HTML template, no Swift markdown parser dependency
- Mermaid and highlight.js need to run in the browser anyway
- Easier to iterate on styling without recompiling

**Implementation tasks:** Task #12 (blocked by Task #10)

---

## 4. File Change Detection

### Mechanism

- Use `DispatchSource.makeFileSystemObjectSource` to watch the open file for write events

### UI

- Non-intrusive banner at the top of the markdown view: **"File changed on disk"** with a **Reload** button and a **Dismiss** (×) button
- Clicking Reload re-reads the file and re-renders, preserving scroll position via JS `window.scrollY` save/restore
- Banner auto-dismisses on manual reload or tab close

### Edge Cases

- **File deleted** → show "File no longer exists" banner; tab stays open with last rendered content
- **File moved/renamed** → treated as deleted (watcher loses the file descriptor)
- **Watcher cleanup** — file watcher is cancelled when the tab closes

**Implementation tasks:** Task #13 (blocked by Task #12)

---

## 5. Future: Text Selection & Annotation (Architecture Prep Only)

The full annotation feature is out of scope for this phase, but the architecture is set up to support it.

### JS → Swift Bridge (built now)

- Register a `WKScriptMessageHandler` on the web view's `userContentController` with handler name `"annotation"`
- HTML template includes a JS listener on `mouseup`/`selectionchange` that detects text selection
- When text is selected, JS sends selection details to Swift via `window.webkit.messageHandlers.annotation.postMessage({...})`
- Swift handler receives messages but takes no action yet (placeholder)

### Future Phase (not built now)

- SwiftUI popover anchored near the selection with a text input field
- Compose message (quoted text + user comment) and send to a Claude tab
- Coordinate between web view selection coordinates and SwiftUI coordinate space for popover positioning

### Why Prep Now

- Adding the message handler later would require changing both the HTML template and the `NSViewRepresentable`
- The JS selection code is ~15 lines and costs nothing if unused
- Clean separation: the bridge is infrastructure; the UI is the future feature

**Implementation tasks:** Task #14 (blocked by Task #12)

---

## Implementation Order

```
Task #10: Tab System Integration
    ├── Task #11: Quick-Open Dialog
    ├── Task #12: Markdown Rendering Engine
    │       ├── Task #13: File Change Detection
    │       └── Task #14: Annotation Bridge Prep
```

## Key Files to Modify

| File | Change |
|------|--------|
| `Tempest/Models/PaneNode.swift` | Add `.markdownViewer` to `PaneTabKind`, add `markdownFilePath` to `PaneTab` |
| `Tempest/Views/PaneView.swift` | Add menu button, rendering case in ZStack, callback |
| `Tempest/Views/WorkspaceDetailView.swift` | Add `addMarkdownTabToPane()`, update `restoreTab()` |
| `Tempest/Session/SessionStateManager.swift` | Add `MarkdownViewerTabState`, persistence/restoration |

## New Files

| File | Purpose |
|------|---------|
| `Tempest/MarkdownViewer/MarkdownViewerView.swift` | Top-level SwiftUI container |
| `Tempest/MarkdownViewer/MarkdownWebView.swift` | NSViewRepresentable wrapping WKWebView |
| `Tempest/MarkdownViewer/MarkdownHTMLBuilder.swift` | HTML template builder |
| `Tempest/MarkdownViewer/MarkdownFileWatcher.swift` | DispatchSource file change detection |
| `Tempest/MarkdownViewer/MarkdownQuickOpen.swift` | Quick-open dialog view |
| `Tempest/MarkdownViewer/Resources/markdown-it.min.js` | Bundled markdown parser |
| `Tempest/MarkdownViewer/Resources/mermaid.min.js` | Bundled diagram renderer |
