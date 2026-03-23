# Chat History Backend Redesign — SQLite to Ripgrep

## Problem

The original chat history backend ingests all JSONL session files into a SQLite database with FTS5 for full-text search. This approach is unusable on machines with large amounts of Claude session data (~600GB of JSONL files). The database build takes hours, blocks the UI, and must be repeated if the cache is ever invalidated.

Meanwhile, ripgrep (`rg`) can search through the same 600GB of files nearly instantly, with no index-building step.

## Solution

Replace the SQLite-based backend with a three-layer architecture:

| Layer | Purpose | Implementation |
|-------|---------|---------------|
| **Metadata cache** | Session listing and browsing | Lightweight JSON file built from file stats + first few lines of each JSONL |
| **Search** | Full-text search across sessions | Shell out to `rg` (ripgrep) on raw JSONL files |
| **Session viewing** | Read messages for a selected session | Parse the JSONL file on demand with the existing `JSONLParser` |

This eliminates the need to ingest any file content into a database. Startup is near-instant regardless of data volume.

## What Changes

### Files Removed

- `HistoryDatabase.swift` — entire SQLite layer, including schema, FTS5, all queries
- `HistorySyncEngine.swift` — full-content ingestion pipeline, offset tracking, reconciliation

### Files Added

- `HistoryMetadataCache.swift` — lightweight metadata cache
- `RipgrepSearcher.swift` — interface to `rg` for text search
- `HistoryStore.swift` — unified facade replacing `HistoryDatabase` as the dependency views consume

### Files Modified

- `HistoryModels.swift` — model changes (see below)
- `HistoryViewerView.swift` — swap `HistoryDatabase` for `HistoryStore`
- `SessionListView.swift` — remove message count display
- `TempestApp.swift` — swap initialization from database+sync engine to `HistoryStore`

### Files Unchanged

- `JSONLParser.swift` — reused as-is for on-demand session parsing
- `MessageStreamView.swift` — no changes
- `ToolCallView.swift` — no changes

## Metadata Cache

### Purpose

Provides fast session listing and browsing without reading full file contents. Replaces the `sessions` and `projects` SQLite tables.

### What It Stores Per Session

| Field | Source |
|-------|--------|
| Session ID | Filename sans `.jsonl` |
| Project path | Decoded from directory name |
| Encoded project path | Directory name |
| File path on disk | Full path to JSONL file |
| File mtime | `stat()` |
| File size | `stat()` |
| First prompt | First `user` message in first ~20 lines |
| First timestamp | First parseable line's `timestamp` field |
| Last modified timestamp | File mtime (avoids reading end of file) |
| Git branch | `gitBranch` field from first few lines, if present |

### What It Does NOT Store

- **Message count** — would require reading the full file. Omitted from the UI.
- **Summary** — `sessions-index.json` is unreliable, and generating summaries requires full parsing.
- **Message content** — that's ripgrep's job.

### Storage Format

A single JSON file at `~/Library/Application Support/Tempest/history-cache.json`. The entire cache loads into memory on startup. With ~10,000 sessions, this file would be roughly 2-5MB — trivially small.

### Cache Build Process

1. Scan `~/.claude/projects/` for directories
2. For each directory, list `.jsonl` files
3. For each file: `stat()` for mtime/size, read the first ~20 lines, parse to extract first prompt, first timestamp, git branch
4. Write updated cache to disk

### Invalidation

On each scan, compare mtime+size against cached values. Only re-read first lines if they differ. Unchanged files require only a `stat()` call.

### Refresh Cycle

- On app launch: full scan on a background thread
- While running: periodic re-scan every 30 seconds (same interval as the old polling), only re-reading files whose mtime/size changed

## Ripgrep Search

### Purpose

Replaces SQLite FTS5 for full-text search. Searches raw JSONL files directly with no index.

### Invocation

Shell out to `rg` via `Process`:

```
rg --json -i --max-count 3 "<query>" <search-path>/
```

- `--json` — structured output with file paths, line numbers, and match text
- `-i` — case-insensitive matching
- `--max-count 3` — limit matches per file (we only need to know which sessions matched, not every occurrence)

### Search Scoping

| Scope | Search path |
|-------|------------|
| Current Project | `~/.claude/projects/<encoded-path>/` |
| All Projects | `~/.claude/projects/` |

### Result Processing

1. Parse `rg` JSON output line by line
2. Group matches by file path
3. Map file paths to session IDs (filename sans `.jsonl`)
4. Look up each matching session in the metadata cache to build `[SessionSummary]`
5. Return results ordered by file mtime (most recent first)

### In-Session Search (Deferred)

The views already perform client-side filtering on loaded messages, so in-session search works without ripgrep. A future enhancement could use `rg` against a single JSONL file for very large sessions, but this is out of scope for the initial implementation.

### Debouncing

300ms debounce on search input to avoid spawning excessive `rg` processes during typing.

### Trade-offs vs. FTS5

| | FTS5 | ripgrep |
|--|------|---------|
| Relevance ranking | BM25 | None (recency-ordered) |
| Prefix matching | Yes (`tempes` -> `tempest`) | Substring matching (more flexible) |
| Index build time | Hours for 600GB | Zero |
| Staleness | Can lag behind file changes | Always current |
| Availability | Built-in | Requires `rg` on PATH |

### ripgrep Availability

Look for `rg` on the system PATH at startup. If not found, search functionality is unavailable and the UI shows a message suggesting `brew install ripgrep`. We do not bundle ripgrep.

## Session Viewing

### Purpose

Replaces the `messages(forSession:)` SQLite query. Loads messages on demand when a session is selected.

### How It Works

1. User selects a session — file path is known from the metadata cache
2. Parse the full JSONL file using `JSONLParser.parseFile(at:, fromOffset: 0)`
3. Convert `[ParsedMessage]` into `[SessionMessage]` for the views

### Performance

Individual session files are small relative to the total dataset (typically 1-50MB). Parsing a single file on a background thread is fast. The 600GB problem was about ingesting *all* files at once; reading one file on demand is fine.

### No In-Memory Caching

Parsed messages are not cached. Re-selecting a session re-parses the file. This keeps memory usage low and avoids staleness. If specific large sessions prove slow, caching can be added later.

## HistoryStore Facade

### Purpose

Single point of contact for the views, replacing `HistoryDatabase`. Coordinates the metadata cache and ripgrep searcher internally.

### API

```swift
final class HistoryStore: @unchecked Sendable {
    /// Browse sessions (reads from metadata cache)
    func sessions(for scope: SearchScope) -> [SessionSummary]

    /// Search sessions (shells out to rg)
    func searchSessions(query: String, scope: SearchScope) async -> [SessionSummary]

    /// Load a session's messages (parses JSONL on demand)
    func messages(forSession sessionId: String) async -> [SessionMessage]

    /// Refresh the metadata cache (scan dirs, stat files)
    func refresh() async

    /// Start periodic background refresh
    func startWatching()

    /// Stop periodic refresh
    func stopWatching()
}
```

### Environment Integration

Injected via SwiftUI environment, replacing the current `historyDatabase` key:

```swift
@Environment(\.historyStore) var historyStore
```

## Model Changes

### SearchScope

```swift
// Before
enum SearchScope {
    case project(id: Int)
    case allProjects
}

// After
enum SearchScope {
    case project(path: String)  // encoded project path
    case allProjects
}
```

No more database-assigned integer IDs. The encoded directory name is the project identity.

### SessionSummary

```swift
// Before
struct SessionSummary {
    let id: String
    let projectId: Int
    let summary: String?
    let firstPrompt: String?
    let messageCount: Int?
    let createdAt: String?
    let modifiedAt: String?
    let gitBranch: String?
}

// After
struct SessionSummary {
    let id: String
    let projectPath: String      // encoded project path (was projectId: Int)
    let firstPrompt: String?
    let createdAt: String?
    let modifiedAt: String?
    let gitBranch: String?
    // summary removed (unreliable source)
    // messageCount removed (requires full parse)
}
```

`displayTitle` falls back to `firstPrompt ?? "Untitled Session"` (no more `summary` field). The existing `stripTags` helper is retained since raw JSONL content can contain XML-like tags (e.g., `<command-name>`).

### SessionMessage

```swift
// Before
struct SessionMessage: Identifiable {
    let id: Int  // SQLite rowid
    ...
}

// After
struct SessionMessage: Identifiable {
    let id: Int  // message index within session
    ...
}
```

Same type, different semantic — the message index (already computed during parsing) serves as the identity.

## View Changes

### HistoryViewerView

- Swap `HistoryDatabase` dependency for `HistoryStore`
- `computeInitialScope()` uses encoded path directly instead of database project ID lookup
- `loadSessions()` and `selectSession()` call `HistoryStore` methods

### SessionListView

- Remove message count from session row (`"42 msgs"` label removed)

### TempestApp.swift

- Create `HistoryStore()` instead of `HistoryDatabase()` + `HistorySyncEngine()`
- Call `store.refresh()` on background task, then `store.startWatching()`
- Inject via `.environment(\.historyStore, store)`

### MessageStreamView

- Remove any references to `summary.messageCount` (the field no longer exists on `SessionSummary`)
- No other changes — continues to consume `[SessionMessage]` as before

### No Changes Required

- `ToolCallView` — consumes `ToolCallInfo`, unchanged
- `JSONLParser` — reused as-is

## Testing Strategy

### Metadata Cache Tests

- Scan a directory of fixture JSONL files, verify correct metadata extraction
- Verify invalidation: modify a file's mtime, re-scan, confirm cache updates
- Verify unchanged files are not re-read (only stat'd)

### RipgrepSearcher Tests

- Search fixture files, verify correct session IDs returned
- Verify scoping (project vs. all projects)
- Verify graceful handling when `rg` is not on PATH

### HistoryStore Integration Tests

- End-to-end: fixture JSONL files on disk -> `sessions(for:)` returns correct list -> `searchSessions(query:)` finds matches -> `messages(forSession:)` returns parsed messages

### Session Viewing Tests

- Parse a fixture JSONL file on demand, verify `[SessionMessage]` output matches expected content
- Existing `JSONLParserTests` continue to cover parsing logic

### What We Skip

- Performance benchmarks against the old SQLite approach — the entire point is that ripgrep doesn't need benchmarking at this scale.
- Mocking ripgrep — tests use real `rg` against fixture files.

## Database Cleanup

The old `~/Library/Application Support/Tempest/history.db` file is not automatically cleaned up. With only two machines affected, manual deletion is sufficient.

## Future Considerations

Out of scope but informing the architecture:

- **Caching parsed sessions** — if large individual session files prove slow to parse, add an LRU cache in `HistoryStore`
- **Bundling ripgrep** — if distribution requires it, `rg` could be bundled as a binary resource
- **Message count** — could be re-added cheaply via `wc -l` if desired
- **Search result snippets** — ripgrep's `--json` output includes match context, which could power snippet previews in the session list
- **Ranked search** — ripgrep match counts per file could serve as a rough relevance signal
