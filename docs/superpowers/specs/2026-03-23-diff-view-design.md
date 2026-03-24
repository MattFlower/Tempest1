# Diff View Design Spec

**Date:** 2026-03-23
**Status:** Draft
**Spec path:** `docs/superpowers/specs/2026-03-23-diff-view-design.md`

## Context

Tempest manages AI workspaces where Claude makes code changes. Humans need to review these changes before they reach production. Traditional diff tools show _what_ changed, but when AI wrote the code, humans also need to understand _why_. Tempest already parses Claude's JSONL logs and has a History Viewer — the Diff View connects these capabilities, showing changes alongside the AI conversation that produced them.

**First use case:** Review local uncommitted changes before opening a PR (read-only v1).

**Future use cases (not in scope):** Manual commits/staging, PR review, highlighting diffs to ask questions about them.

## Architecture

Three protocol-based layers composing into a full-screen Diff View.

### Existing Components (reuse, extend where noted)

- **VCSProvider** (`Tempest/VCS/VCSProvider.swift`) — Protocol with `diff()` and `status()` methods. Implementations: `GitProvider`, `JJProvider`. Reuse as-is.
- **HistoryStore** (`Tempest/History/HistoryStore.swift`) — Unified facade coordinating `HistoryMetadataCache` (JSON file-based session metadata) and `RipgrepSearcher` (full-text search via ripgrep). Key methods: `sessions(for:)`, `messages(forSession:)` (async, loads from JSONL on-demand), `searchSessions(query:scope:)`. **Extend:** add `messagesWithToolCallsForFile(_:scope:)` method that uses `RipgrepSearcher` to find JSONL lines containing the file path, then parses matching sessions to extract relevant `SessionMessage` records with their tool calls.
- **JSONLParser** (`Tempest/History/JSONLParser.swift`) — Parses Claude JSONL into `ParsedMessage` structures with tool call extraction. Reuse as-is.
- **HistoryModels** (`Tempest/History/HistoryModels.swift`) — `SessionSummary`, `SessionMessage`, `ToolCallInfo` models. Reuse as-is.

### New Protocol Layers

#### 1. DiffProvider

Parses raw diff output from VCSProvider into structured models.

```swift
protocol DiffProvider: Sendable {
    func fetchDiff(for workspace: TempestWorkspace) async throws -> DiffSet
}
```

**Implementation:** `VCSDiffProvider` — calls `VCSProvider.diff()`, parses unified diff format into `DiffSet`.

#### 2. AIContextProvider

Maps file paths to Claude session data for the AI context panel.

```swift
protocol AIContextProvider: Sendable {
    func context(for filePath: String, in workspace: TempestWorkspace) async throws -> FileAIContext?
    func timeline(for filePath: String, in workspace: TempestWorkspace) async throws -> FileChangeTimeline?
}
```

**Implementation:** `HistoryAIContextProvider` — queries `HistoryStore` for sessions with tool calls matching the file path (using ripgrep to search JSONL files). Builds `FileChangeTimeline` from matching Edit/Write tool calls.

#### 3. DiffRenderer

Renders a file's diff content. Protocol-based for swappability (user requirement).

Since SwiftUI views are value types with associated `Body` types, we use a generic factory pattern rather than a `View`-conforming protocol:

```swift
/// Protocol for diff rendering implementations
protocol DiffRendering: Sendable {
    associatedtype RenderedView: View
    func makeView(fileDiff: FileDiff, rawDiff: String) -> RenderedView
}

/// Delegate for bidirectional communication (future: highlight-and-ask)
protocol DiffRenderingDelegate: AnyObject {
    func diffRenderer(didSelectLines range: ClosedRange<Int>, in filePath: String)
}
```

The composing `DiffView` uses a generic parameter `<Renderer: DiffRendering>` to stay type-safe without `AnyView` erasure.

**V1 Implementation:** `WebDiffRenderer: DiffRendering` — WKWebView wrapping diff2html.js. Its `makeView()` returns an `NSViewRepresentable` wrapping `WKWebView`.

## Data Models

### Diff Models

```swift
struct DiffSet {
    let files: [FileDiff]
    let timestamp: Date
}

struct FileDiff: Identifiable {
    let id: String                 // File path
    let path: String
    let status: FileChangeStatus
    let hunks: [Hunk]
    let rawDiff: String            // For WKWebView renderer
}

enum FileChangeStatus {
    case modified, added, deleted, renamed(from: String)
}

struct Hunk: Identifiable {
    let id: UUID
    let header: String
    let lines: [DiffLine]
}

struct DiffLine {
    let type: LineType
    let content: String
    let oldLineNumber: Int?
    let newLineNumber: Int?
}

enum LineType {
    case context, addition, deletion
}
```

### AI Context Models

```swift
struct FileAIContext {
    let filePath: String
    let sessions: [AISessionContext]
    let totalChanges: Int
}

struct AISessionContext {
    let sessionId: String
    let sessionSummary: String
    let messages: [SessionMessage]    // Reused from HistoryModels
    let fileChanges: [FileChangeEvent]
}

struct FileChangeEvent: Identifiable {
    let id: UUID
    let messageIndex: Int
    let toolName: String
    let inputSummary: String
    let timestamp: Date
}

struct FileChangeTimeline {
    let filePath: String
    let changes: [FileVersionChange]
    var currentIndex: Int

    var canGoBack: Bool { currentIndex > 0 }
    var canGoForward: Bool { currentIndex < changes.count - 1 }
}

struct FileVersionChange: Identifiable {
    let id: UUID
    let index: Int
    let timestamp: Date
    let sessionId: String
    let toolName: String
    let detail: ToolChangeDetail
    let conversationContext: String
}

enum ToolChangeDetail {
    case edit(oldString: String, newString: String)
    case write(fullContent: String)
    case unknown(summary: String)
}
```

## UI Layout

Full-screen view with three zones:

```
┌─────────────────────────────────────────────────────────┐
│  [Dashboard]  [Terminal]  [▮Diff View▮]   workspace-name│  ← Toolbar segmented control
├────────────┬────────────────────────────────────────────┤
│ Changes    │ src/VCS/VCSProvider.swift  +12 −3  Hunk 1/3│
│            │────────────────────────────────────────────│
│ M Content… │  15  15   func createWorkspace(…)          │
│ M Tempest… │  16  16   func listWorkspaceNames(…)       │
│▮M VCSProv…▮│  17  --  -func diff(…) -> String           │  ← Unified diff
│ A DiffPro… │  --  17  +func diff(…) -> DiffSet           │
│ A DiffRen… │  18  --  -func status(…) -> String          │
│ M Workspa… │  --  18  +func status(…) -> [FileStatus]    │
│ D OldHelp… │  19  19   func archiveWorkspace(…)          │
│            │                                            │
├────────────┴────────────────────────────────────────────┤
│ AI Context │ Session: "Refactor VCS…"   Change 2/3 ◀ ▶ │  ← AI context panel (purple border)
│            │                                            │
│ You: Refactor VCSProvider to return structured types…   │  ← Conversation thread
│ Claude: I'll update the protocol…                       │
│ [📝 Edit VCSProvider.swift — Changed return types] CURR │  ← Highlighted waypoint
│ Claude: Now I'll update implementations…                │
└─────────────────────────────────────────────────────────┘
```

### File Tree Sidebar
- Change status badges: M (modified, teal), A (added, green), D (deleted, red)
- Purple "AI" badge on files that Claude touched
- Click to select file and load its diff + AI context
- Summary bar at top: "5 modified, 2 added, 1 deleted"

### Unified Diff Pane
- Rendered via WKWebView + diff2html.js (v1)
- Dual line numbers (old/new)
- Color-coded: green background for additions, red for deletions
- Hunk navigation (prev/next) in the header bar
- File path and change stats (+N −M) in header

### AI Context Panel
- Bottom panel with purple top border (draggable divider for resizing)
- Header: session name, "Change N of M" with Prev/Next buttons
- Body: conversation thread (user prompts + assistant responses)
- Tool call waypoints highlighted with purple background and "CURRENT" badge
- First change to the selected file is auto-scrolled to on file selection
- Prev/Next navigates between FileChangeEvents for this file

### Toolbar Segmented Control
- Three modes: Dashboard, Terminal, Diff View
- Centered in the existing `WorkspaceToolbar` HStack (between workspace name on left and action buttons on right)
- Keyboard shortcuts: **Cmd+Shift+1/2/3** (Cmd+1–9 is already used for workspace switching in `TempestApp.swift`)
- Uses existing NotificationCenter command pattern from TempestApp.swift

## Navigation Integration

### WorkspaceViewMode

```swift
enum WorkspaceViewMode: CaseIterable {
    case dashboard
    case terminal
    case diffView
}
```

- Added as `@State` on `WorkspaceDetailView`
- The existing pane/tab system is the Terminal mode's content — unchanged
- Diff View mode replaces the pane tree with the `DiffView`
- Dashboard mode is a placeholder for now (can show workspace summary)

### Entry Points
- Toolbar segmented control (always visible in WorkspaceToolbar)
- Cmd+Shift+1/2/3 keyboard shortcuts via NotificationCenter (avoids conflict with existing Cmd+1–9 workspace switching)
- The current terminal view becomes Cmd+Shift+2 (Terminal mode)

## Key Files to Create

| File | Purpose |
|------|---------|
| `Tempest/DiffView/Models/DiffModels.swift` | DiffSet, FileDiff, Hunk, DiffLine |
| `Tempest/DiffView/Models/AIContextModels.swift` | FileAIContext, FileChangeTimeline, etc. |
| `Tempest/DiffView/Providers/DiffProvider.swift` | DiffProvider protocol + VCSDiffProvider |
| `Tempest/DiffView/Providers/AIContextProvider.swift` | AIContextProvider protocol + HistoryAIContextProvider |
| `Tempest/DiffView/Rendering/DiffRenderer.swift` | DiffRendering protocol + DiffRenderingDelegate (delegate is a stub for v1, not wired up — reserved for future highlight-and-ask feature) |
| `Tempest/DiffView/Rendering/WebDiffRenderer.swift` | WKWebView + diff2html implementation |
| `Tempest/DiffView/Rendering/diff2html-resources/` | Bundled diff2html.js + CSS |
| `Tempest/DiffView/Views/DiffView.swift` | Main composing view |
| `Tempest/DiffView/Views/FileTreeView.swift` | Changed files sidebar |
| `Tempest/DiffView/Views/AIContextPanelView.swift` | Bottom AI context panel |
| `Tempest/DiffView/Views/DiffHeaderView.swift` | File header + hunk navigation |
| `Tempest/Models/WorkspaceViewMode.swift` | View mode enum |

## Key Files to Modify

| File | Change |
|------|--------|
| `Tempest/Views/WorkspaceDetailView.swift` | Add WorkspaceViewMode state, switch body based on mode |
| `Tempest/TempestApp.swift` | Add Cmd+Shift+1/2/3 keyboard shortcuts, menu items |
| `Tempest/History/HistoryStore.swift` | Add `messagesWithToolCallsForFile(_:scope:)` method using RipgrepSearcher for file-path-based session lookup |

Note: File change statuses (modified/added/deleted/renamed) are parsed from the unified diff output directly — no need to extend VCSProvider.

## Parsing Strategy

### Unified Diff Parsing
The unified diff format from `jj diff` / `git diff`:
1. `diff --git a/path b/path` — file boundary
2. `--- a/path` / `+++ b/path` — old/new file
3. `@@ -old,count +new,count @@` — hunk header
4. Lines prefixed with ` ` (context), `+` (addition), `-` (deletion)

Parse into `DiffSet` for the file tree and AI correlation. Pass raw string to diff2html for rendering.

### AI Context Correlation
1. Get list of changed file paths from `DiffSet`
2. For each file, call new `HistoryStore.messagesWithToolCallsForFile(_:scope:)` — this uses `RipgrepSearcher` to search JSONL files for lines containing the file path, then parses matching files with `JSONLParser` to extract relevant `SessionMessage` records with tool calls. This aligns with the ripgrep-based architecture (no SQLite).
3. Group matching messages by session, order by timestamp
4. Parse `ToolCallInfo.fullInput` JSON to extract `old_string`/`new_string` for Edit calls → build `FileChangeTimeline`

## Design Principles

- **Modular rendering**: DiffRenderer protocol allows swapping WKWebView for native rendering later
- **Bidirectional renderer**: Protocol includes delegate for user interactions (selection) even though v1 doesn't wire it up
- **Reuse existing infrastructure**: VCSProvider, JSONLParser, SessionMessage reused as-is; HistoryStore extended with one new ripgrep-based query method
- **Read-only v1**: No staging, committing, or reverting. Pure review experience.
- **Future-ready**: FileChangeTimeline supports version time-travel. DiffRendererDelegate supports highlight-and-ask.

## Verification

### Manual Testing
1. Open Tempest with a workspace that has uncommitted changes
2. Press Cmd+Shift+3 or click "Diff View" in toolbar → should show the diff view
3. File tree should list all changed files with correct status badges
4. Click a file → unified diff renders in the center pane
5. If Claude made the change → AI badge visible, AI context panel shows conversation
6. Click Prev/Next in AI context panel → navigates between change waypoints
7. Press Cmd+Shift+2 → returns to terminal view, state preserved
8. Drag the divider between diff and AI context panel → resizes

### Unit Tests
- `DiffParserTests`: Parse sample unified diffs into DiffSet models
- `AIContextProviderTests`: Mock HistoryDatabase, verify file-to-session correlation
- `FileChangeTimelineTests`: Verify forward/backward navigation, boundary conditions
- `WebDiffRendererTests`: Verify HTML generation with diff2html

### Edge Cases
- File with no AI context (manual change) → AI panel shows "No AI context for this file"
- File changed by multiple sessions → Combined timeline showing all changes across sessions, ordered chronologically
- Binary files → Show "Binary file changed" placeholder
- Very large diffs → Verify WKWebView performance, consider lazy loading hunks
- Renamed files → Show old path → new path in file tree
