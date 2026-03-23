# Chat History Viewer — Design Spec

## Overview

A viewer for Claude Code session history, integrated into Tempest as a new tab type. Provides browsing and full-text search across all Claude sessions, with a responsive layout that adapts to available space. Designed as a reusable SwiftUI component for embedding in future contexts (e.g., diff view, inspector panel).

## Data Source

Claude Code stores session data in `~/.claude/`:

- `projects/<encoded-path>/` — per-project directories containing session JSONL files. The `<encoded-path>` is the absolute project path with `/` replaced by `-` (e.g., `/Users/mflower/code/myapp` → `-Users-mflower-code-myapp`)
- `projects/<encoded-path>/sessions-index.json` — per-project index with session metadata (summary, first prompt, message count, dates, branch, project path)
- Each session is a JSONL file where each line is a JSON object with a `type` field

**Note:** "Session" in this spec refers to a *Claude Code session* (identified by a UUID string from the JSONL filename), not a Tempest terminal `Session` (the existing `Session` model in `Models/Session.swift`). The data layer uses distinct types (`SessionSummary`, `SessionMessage`) to avoid confusion.

**Relevant message types (imported):**

| Type | Content |
|------|---------|
| `user` | User prompts — `message.content` contains the text |
| `assistant` | Claude responses — `message.content` is an array of `text` and `tool_use` blocks |
| `system` | System messages — stored but not indexed for search |

**Skipped message types (not imported):**

| Type | Reason |
|------|--------|
| `queue-operation` | Noise — dominates message count (e.g., 3,279 of 4,312 in one session) |
| `progress` | Internal progress events, no user-facing value |
| `file-history-snapshot` | Large binary-ish data, no search value |

## Storage — SQLite with FTS5

**Database location:** `~/Library/Application Support/Tempest/history.db`

This keeps Tempest's data out of Claude Code's `~/.claude/` directory, avoiding potential conflicts if Claude Code performs cleanup. The app currently runs without sandboxing (`com.apple.security.app-sandbox: false`); if sandboxing is enabled in the future, this path is already within the standard Application Support location.

### Schema

```sql
CREATE TABLE projects (
    id INTEGER PRIMARY KEY,
    path TEXT UNIQUE NOT NULL,
    encoded_path TEXT NOT NULL
);

CREATE TABLE sessions (
    id TEXT PRIMARY KEY,
    project_id INTEGER NOT NULL REFERENCES projects(id),
    summary TEXT,
    first_prompt TEXT,
    message_count INTEGER,
    created_at TEXT,
    modified_at TEXT,
    git_branch TEXT,
    source_file TEXT NOT NULL,
    source_mtime REAL NOT NULL,
    last_imported_offset INTEGER DEFAULT 0,
    is_deleted INTEGER DEFAULT 0
);

CREATE TABLE messages (
    id INTEGER PRIMARY KEY,
    session_id TEXT NOT NULL REFERENCES sessions(id),
    uuid TEXT,
    type TEXT NOT NULL,
    timestamp TEXT,
    message_index INTEGER NOT NULL,
    text_content TEXT,
    tool_calls TEXT,
    searchable_text TEXT
);

CREATE VIRTUAL TABLE messages_fts USING fts5(
    searchable_text,
    content='messages',
    content_rowid='id'
);
```

### What Gets Indexed in FTS

- **User messages:** full text content
- **Assistant messages:** text blocks + tool call names + tool input summaries
  - `Bash`: the `command` field
  - `Read`: the `file_path` field
  - `Grep`: the `pattern` field
  - `Edit`: the `file_path` field + abbreviated old/new strings
  - Other tools: tool name + stringified input keys
- **System messages:** stored in `messages` table but not indexed in FTS (their `searchable_text` column is left NULL)

### FTS Sync

The FTS5 table uses `content='messages'`, which means it does not auto-sync with the `messages` table. `HistoryDatabase` explicitly inserts into `messages_fts` as part of the same batch transaction when importing messages. Each row's `searchable_text` is constructed at import time by extracting and concatenating the relevant fields described above, then stored in both the `messages.searchable_text` column and the FTS index.

## Sync Strategy

Session JSONL files are created and modified by Claude Code independently of Tempest. The sync engine must detect external changes reliably.

### On Every Launch (Reconciliation Pass)

1. Scan all `~/.claude/projects/*/` directories for JSONL files
2. For each file, compare current `mtime` and file size against `source_mtime` and `last_imported_offset` in the database
3. If mtime is newer or file is larger: read from `last_imported_offset` to end of file, import new messages, update stored values
4. If file is new (not in DB): full import
5. If file is gone: mark session as deleted
6. Scan for new project directories not previously tracked

This reconciliation runs on a background actor. The UI shows whatever is already in SQLite immediately and updates reactively as new data is processed.

### Continuous Sync (While Running)

- **File system watchers** (`DispatchSource`) on:
  - `~/.claude/projects/` — detect new project directories
  - Each project directory — detect new session JSONL files
  - Active JSONL files — detect appended messages
- **Polling fallback** every ~30 seconds: stat all known JSONL files for mtime changes, scan for new project directories. Catches anything file watchers miss.
- **Incremental appends:** JSONL files are append-only. When a file changes, read only from `last_imported_offset` to end of file.
- **Deletion handling:** if a JSONL file disappears, set `is_deleted = 1` on the session. Deleted sessions are excluded from the session list and search results. They are permanently purged from the database on the next full reconciliation pass if the source file is still absent.

### Import Performance

- Parse on a background actor, batch SQLite inserts in transactions of ~1000 rows
- Skip noise message types entirely during parsing
- Indexed data is roughly 20–30% of raw JSONL size

### sessions-index.json

Each project's `sessions-index.json` is read during the reconciliation pass to populate `SessionSummary` metadata (summary, first prompt, message count, branch). If the index file is absent or stale, the sync engine falls back to deriving metadata from the JSONL file contents: first user message as `first_prompt`, message count from rows parsed, branch from the `gitBranch` field on message objects. The index file is never the sole source of truth — it's a fast path for metadata that can be reconstructed.

### Error & Corruption Handling

- **Malformed JSONL lines:** skip the bad line and continue parsing. Log a warning. This handles partial writes from interrupted sessions.
- **`last_imported_offset` beyond file size:** the file was truncated. Reset the offset to 0 and re-import the entire file.
- **Corrupt SQLite database:** delete and rebuild from scratch on next launch. The database is a derived cache — the source JSONL files are authoritative.

## Layout — Responsive

The viewer adapts its layout based on available width.

### Wide Layout (≥ ~600pt)

Side-by-side: session list panel on the left, message stream on the right.

- Session list shows search bar, scope toggle, and scrollable list of sessions
- Selecting a session loads its messages in the right panel
- Session list state (scroll position, selection) persists across layout changes

### Narrow Layout (< ~600pt)

Single-column with navigation:

- Shows either the session list or the message stream, not both
- Session list is the default view
- Selecting a session navigates into the message stream
- Back button returns to the session list

SwiftUI's `GeometryReader` drives the layout switch. The width threshold may be user-adjustable in the future but starts as a sensible default.

## Tab System Integration

The history viewer is a new tab type alongside the existing `.claude` and `.shell` tabs.

### Changes to Existing Types

- **`PaneTabKind`** (in `PaneNode.swift`): add a `.historyViewer` case
- **`PaneTabKindState`** (in `SessionStateManager.swift`): add a `.historyViewer` case for persistence, including the selected session ID, scroll position, and active search query/scope
- **`PaneTab`**: currently tightly coupled to `TerminalViewState`. The history viewer tab does not have a terminal — `PaneTab` needs a way to hold either a terminal state or a history viewer state. This can be modeled as an associated value on `PaneTabKind` or a separate optional property.
- **`PaneView`**: add a case to render `HistoryViewerView` when the tab kind is `.historyViewer`, injecting the shared `HistoryDatabase` instance

### Opening a History Viewer Tab

- **Menu item:** "View > Chat History" with a keyboard shortcut (e.g., Cmd+Shift+H)
- **Notification:** `Notification.Name.chatHistoryRequested`, following the existing pattern for `.newSessionRequested`, `.newShellRequested`, etc.
- The history viewer is per-workspace (each workspace can have its own history viewer tab), defaulting to that workspace's project scope

### Current Project Scope Mapping

To determine the "current project" for scope filtering, Tempest maps the workspace's repository path to a Claude project directory. The mapping converts the absolute path to the encoded form used by Claude Code (replacing `/` with `-`). For example, workspace path `/Users/mflower/code/myapp` maps to `~/.claude/projects/-Users-mflower-code-myapp/`. If no matching project directory exists, the "Current Project" scope shows an empty list with a message indicating no Claude sessions were found for this workspace.

## Session List

- **Default sort:** chronological, most recent first
- **Each entry shows:** summary (or first prompt as fallback), relative date, message count, git branch as a badge
- **Scope toggle:** "Current Project" (default) and "All Projects"
  - In "All Projects" mode, each session entry includes a project path badge
- **Grouping:** flat chronological list by default. Grouping by branch or project is a potential future enhancement.

## Message Rendering — Compact by Default

### User Messages

- Shown in full
- Label: person silhouette icon (accent-colored 18px badge) + "YOU" + timestamp

### Assistant Messages

- Text truncated to ~3 lines with "Show more ▾" to expand
- Label: ✦ sparkle icon (amber/orange 18px badge) + "CLAUDE" + timestamp
- Tool calls rendered as collapsed single-line summaries below the text:
  - Format: `▶ ToolName  summary` (e.g., `▶ Bash  git log --oneline -5 src/session/`)
  - Summary extracted from the most meaningful input field per tool type

### Expanded Tool Call

Clicking a collapsed tool call expands it inline:

- Header row with `▼ ToolName  summary`
- Input section: the tool's input parameters in a code-styled block
- Output section: the tool's result/output in a code-styled block

Expand/collapse state is ephemeral — resets to collapsed on tab restore.

### System Messages

Stored but not displayed by default. Could be shown via a toggle in a future iteration.

## Search

### UX — Adapts to Layout

**Wide layout:**
- Search bar at the top of the session list panel
- Typing filters the session list in real-time — non-matching sessions hide
- Selecting a filtered session shows it on the right with matching messages highlighted and prev/next navigation

**Narrow layout:**
- Search bar at the top of the view
- Typing shows a filtered list of matching sessions (replacing the message stream)
- Selecting a session navigates into it with matches highlighted and prev/next navigation
- Back button returns to the filtered list

### Backend

- FTS5 query against `messages_fts` virtual table
- BM25 ranking for result ordering
- Session-level: `SELECT DISTINCT session_id FROM messages_fts WHERE searchable_text MATCH ?`
- Message-level within session: filtered by session_id + FTS match
- Prefix search via FTS5 prefix queries (typing "auth" matches "authentication")
- 150ms debounce on input to prevent query storms

### Search Scope

- **Current Project:** searches only sessions belonging to the current workspace's project
- **All Projects:** searches across all indexed sessions

### Highlights

- Matching text gets a subtle background tint in the message stream
- Session list shows a snippet of matching text under each result

## Session Persistence

When Tempest restarts and restores a history viewer tab, it remembers:

- Which session was selected
- Scroll position in the message stream
- Search query and scope (if active)

Expand/collapse state of tool calls resets to collapsed on restore.

This integrates with the existing `SessionStateManager` by extending the persisted state to include history viewer tab data.

## Architecture & Components

### Data Layer (UI-independent)

| Component | Responsibility |
|-----------|---------------|
| `HistoryDatabase` | SQLite management, schema, FTS5 queries. Exposes async methods: `search(query:scope:)`, `sessions(for:)`, `messages(for:)` |
| `HistorySyncEngine` | JSONL parsing, initial import, launch reconciliation, file watching, incremental appends. Writes to `HistoryDatabase` |
| `SessionMessage` | Model for an individual message (distinct from the existing `Session` model for running terminal sessions) |
| `SessionSummary` | Model for session metadata (from index or derived) |

### View Layer (Reusable)

| Component | Responsibility |
|-----------|---------------|
| `HistoryViewerView` | Top-level component. Takes `HistoryDatabase` dependency. Switches layout based on available width |
| `SessionListView` | Filterable session list with search bar and scope toggle |
| `MessageStreamView` | Renders messages for a selected session. Handles expand/collapse, search highlighting, truncation |
| `ToolCallView` | Collapsed/expanded rendering of a single tool call |

### Integration

- `HistoryDatabase` and `HistorySyncEngine` are initialized once at the app level, shared across all history viewer tabs and future embeddings
- The tab system creates `HistoryViewerView` and injects the shared database
- Future contexts (diff view, inspector) can embed `MessageStreamView` directly, pointing at specific sessions or filtered message sets

## Testing Strategy

### Data Layer Tests

- `HistoryDatabase`: schema creation, FTS5 queries, search ranking, prefix matching, scope filtering
- `HistorySyncEngine`: JSONL parsing for each message type, incremental append handling, mtime-based reconciliation, handling of deleted/corrupt files
- Use real temp SQLite databases and fixture JSONL files — no mocking the database

### View Layer Tests

- Layout breakpoint verification — side-by-side vs single-column at the width threshold
- View model unit tests: search debouncing, session filtering, expand/collapse state

### Integration Tests

- End-to-end: write JSONL fixture → sync → search → verify correct session and message returned
- File watching: append to a JSONL file while viewer is open → verify new content appears

### Session Persistence Tests

- Save and restore a history viewer tab → verify same session selected and scroll position preserved
- Extends the existing session persistence test suite

### What We Skip

- Exhaustive testing of Claude's session format — it's external and could change. We parse what we understand and gracefully ignore what we don't.
- UI automation tests — the view layer is simple enough for preview-based testing.

## Future Considerations

These are explicitly out of scope for the initial implementation but inform the architecture:

- **Diff view integration:** navigate from a diff to the Claude session messages that produced it. The `MessageStreamView` component and database queries support this use case by design.
- **Embedding in other contexts:** the view layer is a standalone SwiftUI component with a database dependency, not coupled to the tab system.
- **Session grouping:** group by branch or project in the session list.
- **Advanced search:** date range filters, tool type filters, regex search.
