# Chat History Ripgrep Backend Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the unusably slow SQLite+FTS5 chat history backend with a fast, zero-ingestion approach using a lightweight metadata cache + ripgrep for search + on-demand JSONL parsing.

**Architecture:** Three cooperating layers — HistoryMetadataCache (JSON file built from file stats + first lines), RipgrepSearcher (shells out to `rg`), and HistoryStore (facade that views consume). No database, no content ingestion, instant startup even with 600GB of session data.

**Tech Stack:** Swift 6, SwiftUI, Foundation Process API, ripgrep CLI, JSON Codable

**Spec:** `docs/superpowers/specs/2026-03-23-chat-history-ripgrep-backend-design.md`

---

## File Map

### Create
| File | Responsibility |
|------|---------------|
| `Tempest/History/HistoryMetadataCache.swift` | Scan dirs, stat files, read first ~20 lines, persist to JSON |
| `Tempest/History/RipgrepSearcher.swift` | Shell out to `rg`, parse JSON output, return matching file paths |
| `Tempest/History/HistoryStore.swift` | Facade + environment key, coordinates cache + searcher |
| `TempestTests/History/HistoryMetadataCacheTests.swift` | Cache scan, invalidation, persistence, scoping |
| `TempestTests/History/RipgrepSearcherTests.swift` | Search matching, scoping, rg-not-found handling |
| `TempestTests/History/HistoryStoreTests.swift` | Integration: browse + search + message loading |

### Modify
| File | Changes |
|------|---------|
| `Tempest/History/HistoryModels.swift` | SearchScope `.project(path:)`, remove `projectId`/`summary`/`messageCount` from SessionSummary |
| `Tempest/History/Views/HistoryViewerView.swift` | Swap HistoryDatabase→HistoryStore, add 300ms debounce, simplify scope |
| `Tempest/History/Views/SessionListView.swift` | Remove message count, add `projectScope` param, fix scope button |
| `Tempest/History/Views/MessageStreamView.swift` | Remove `summary.messageCount` reference (line 208) |
| `Tempest/Views/PaneView.swift` | Change env key from `historyDatabase` to `historyStore` (lines 50, 79-86) |
| `Tempest/TempestApp.swift` | Replace DB+engine init with HistoryStore (lines 67-68, 82, 100-111) |

### Delete
| File | Reason |
|------|--------|
| `Tempest/History/HistoryDatabase.swift` | Entire SQLite layer replaced |
| `Tempest/History/HistorySyncEngine.swift` | Full-content ingestion replaced |
| `TempestTests/History/HistoryDatabaseTests.swift` | Schema tests removed (model tests relocated) |
| `TempestTests/History/HistorySyncEngineTests.swift` | Sync engine removed |
| `TempestTests/History/HistoryIntegrationTests.swift` | Old integration test replaced |

### Unchanged
- `Tempest/History/JSONLParser.swift` — reused as-is
- `Tempest/History/Views/ToolCallView.swift`
- `TempestTests/History/JSONLParserTests.swift`

---

## Compilation Note

Because the model changes (Task 1) break all consumers, Tasks 1-6 form one atomic change. The TDD rhythm applies within each task (write test, then impl), but the project won't compile until all tasks are done. Run `xcodebuild test` after Task 6. Tasks 7-8 are separate commits.

**Commit sequence:**
1. Tasks 1-6: "Replace SQLite chat history backend with ripgrep-based approach"
2. Task 7: "Remove old SQLite history backend files"
3. Task 8: "Add integration tests for ripgrep history backend"

---

## Task 1: Update HistoryModels

**Files:**
- Modify: `Tempest/History/HistoryModels.swift`
- Modify: `TempestTests/History/HistoryDatabaseTests.swift` → rename to `HistoryModelTests.swift`

- [ ] **Step 1: Write updated model tests**

Rename `HistoryDatabaseTests.swift` to `HistoryModelTests.swift`. Update the model test class (keep only `HistoryDatabaseTests`, delete `HistoryDatabaseSchemaTests`):

```swift
final class HistoryModelTests: XCTestCase {
    func testSearchScopeProject() {
        let scope = SearchScope.project(path: "-Users-test-repo")
        if case .project(let path) = scope {
            XCTAssertEqual(path, "-Users-test-repo")
        } else { XCTFail() }
    }

    func testSessionSummaryInit() {
        let s = SessionSummary(
            id: "abc-123", projectPath: "-Users-test",
            firstPrompt: "Fix the auth bug",
            createdAt: "2026-03-22T10:00:00Z",
            modifiedAt: "2026-03-22T11:00:00Z",
            gitBranch: "feature/auth"
        )
        XCTAssertEqual(s.displayTitle, "Fix the auth bug")
    }

    func testSessionSummaryFallsBackToUntitled() {
        let s = SessionSummary(
            id: "abc", projectPath: "-Users-test",
            firstPrompt: nil, createdAt: nil, modifiedAt: nil, gitBranch: nil
        )
        XCTAssertEqual(s.displayTitle, "Untitled Session")
    }

    func testSessionSummaryStripsTags() {
        let s = SessionSummary(
            id: "abc", projectPath: "-Users-test",
            firstPrompt: "<command-name>foo</command-name> bar",
            createdAt: nil, modifiedAt: nil, gitBranch: nil
        )
        XCTAssertEqual(s.displayTitle, "foo bar")
    }

    func testToolCallInfoInit() {
        let tc = ToolCallInfo(name: "Bash", inputSummary: "ls -la")
        XCTAssertEqual(tc.name, "Bash")
        XCTAssertEqual(tc.inputParamCount, 1)
    }
}
```

- [ ] **Step 2: Update HistoryModels.swift**

```swift
enum SearchScope: Sendable, Equatable {
    case project(path: String)  // encoded project path
    case allProjects
}

struct SessionSummary: Identifiable, Sendable {
    let id: String
    let projectPath: String
    let firstPrompt: String?
    let createdAt: String?
    let modifiedAt: String?
    let gitBranch: String?

    var displayTitle: String {
        let raw = firstPrompt ?? "Untitled Session"
        return Self.stripTags(raw)
    }

    private static func stripTags(_ string: String) -> String {
        string.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
```

`SessionMessage` and `ToolCallInfo` — no structural changes, just update `id` comment from "SQLite rowid" to "message index within session".

---

## Task 2: Create HistoryMetadataCache

**Files:**
- Create: `Tempest/History/HistoryMetadataCache.swift`
- Create: `TempestTests/History/HistoryMetadataCacheTests.swift`

- [ ] **Step 1: Write tests**

```swift
final class HistoryMetadataCacheTests: XCTestCase {
    var tempDir: URL!
    var cacheFile: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-cache-test-\(UUID().uuidString)")
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test-myapp")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        cacheFile = tempDir.appendingPathComponent("history-cache.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }
}
```

Tests to implement:
- `testScanFindsSessionFiles` — write JSONL, scan, assert session found with correct id/projectPath/firstPrompt
- `testScanExtractsGitBranch` — JSONL with `gitBranch` field, assert extracted
- `testScanSkipsSessionsIndexJson` — `sessions-index.json` not treated as a session
- `testRescanSkipsUnchangedFiles` — scan twice without modifying, second scan should use cached values
- `testSessionsScopedToProject` — two project dirs, assert scoping works
- `testCachePersistsToDisk` — scan, save, new cache loads from file
- `testLookupSessionById` — `filePath(forSessionId:)` returns correct URL

- [ ] **Step 2: Implement HistoryMetadataCache**

Key structure:

```swift
final class HistoryMetadataCache: @unchecked Sendable {
    private let claudeDir: URL
    private let cacheFileURL: URL
    private let lock = NSLock()
    private var entries: [String: CachedSession] = [:]  // sessionId -> CachedSession

    struct CachedSession: Codable {
        let sessionId: String
        let projectPath: String      // encoded path (dir name)
        let filePath: String         // absolute path to .jsonl
        var fileMtime: Double
        var fileSize: Int
        var firstPrompt: String?
        var createdAt: String?
        var modifiedAt: String?      // derived from file mtime as ISO8601
        var gitBranch: String?
    }
}
```

**Scan algorithm:**
1. List dirs in `claudeDir/projects/`
2. For each dir, list `.jsonl` files (skip `sessions-index.json`)
3. For each file: `stat()` for mtime/size, compare against cached entry
4. If changed or new: read first ~20 lines via `JSONLParser.parseLine()` to extract firstPrompt (first user message), first timestamp, gitBranch
5. If file gone: remove entry
6. `modifiedAt` derived from file mtime formatted as ISO8601

**`sessions(for:)` method:** Filter entries by scope, map to `SessionSummary`, sort by `modifiedAt` descending.

**`filePath(forSessionId:)` method:** Look up entry, return file URL.

**`session(forFilePath:)` method:** Reverse lookup by absolute file path (used by RipgrepSearcher).

**Path encoding:** Static `encodePath(_:)` method (same logic as current `HistorySyncEngine.encodePath`). Note: the canonical `encodePath` lives on `HistoryStore` (Task 4) — `HistoryMetadataCache` calls it internally for scan logic but doesn't need to re-expose it.

---

## Task 3: Create RipgrepSearcher

**Files:**
- Create: `Tempest/History/RipgrepSearcher.swift`
- Create: `TempestTests/History/RipgrepSearcherTests.swift`

- [ ] **Step 1: Write tests**

```swift
final class RipgrepSearcherTests: XCTestCase {
    var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-rg-test-\(UUID().uuidString)")
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test-myapp")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }
}
```

Tests (all guarded with `XCTSkipUnless(searcher.isAvailable, "rg not found")`):
- `testSearchFindsMatchingFiles` — two JSONL files, one with "authentication", search returns only matching session
- `testSearchIsCaseInsensitive` — "Authentication" found by "authentication"
- `testSearchScopedToProject` — two project dirs, scoped search returns only one
- `testSearchAllProjects` — same setup, `.allProjects` returns both
- `testSearchReturnsEmptyForNoMatches` — "xyznonexistent" returns empty
- `testRipgrepNotFound` — searcher with invalid path, `isAvailable` is false

- [ ] **Step 2: Implement RipgrepSearcher**

```swift
final class RipgrepSearcher: @unchecked Sendable {
    private let rgPath: String?
    private let claudeDir: URL

    var isAvailable: Bool { rgPath != nil }

    init(claudeDir: URL? = nil) {
        self.claudeDir = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude")
        // Find rg on PATH
        self.rgPath = Self.findRipgrep()
    }

    init(rgPath: String?, claudeDir: URL) {
        self.rgPath = rgPath
        self.claudeDir = claudeDir
    }
}
```

**`search(query:scope:)` method:** Async. Builds args: `["--json", "-i", "--max-count", "3", "--glob", "*.jsonl", query, searchPath]`. Runs via Process+Pipe (follow `GitProvider.swift:100-134` pattern). Parses JSON output: each line with `"type":"match"` has `data.path.text` — collect unique file paths.

**`findRipgrep()` method:** Use `Process` to run `/usr/bin/which rg` and capture output. Return the path if found, nil otherwise.

**Search path:**
- `.allProjects` → `claudeDir/projects/`
- `.project(path:)` → `claudeDir/projects/<encodedPath>/`

---

## Task 4: Create HistoryStore Facade

**Files:**
- Create: `Tempest/History/HistoryStore.swift`
- Create: `TempestTests/History/HistoryStoreTests.swift`

- [ ] **Step 1: Write tests**

```swift
final class HistoryStoreTests: XCTestCase {
    var tempDir: URL!
    var cacheFile: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-store-test-\(UUID().uuidString)")
        cacheFile = tempDir.appendingPathComponent("history-cache.json")
        // Create project structure with JSONL fixture
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test-myapp")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        // Write fixture JSONL...
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }
}
```

Tests:
- `testSessionsReturnsFromCache` — refresh, sessions(for:), assert correct results
- `testSearchSessionsDelegatesToRipgrep` — fixture files, searchSessions, verify matches (skip if rg unavailable)
- `testMessagesLoadsFromJSONL` — messages(forSession:), verify parsed content/types/toolCalls
- `testRefreshUpdatesCache` — add new file after initial refresh, re-refresh, assert new session appears
- `testMessagesForUnknownSessionReturnsEmpty` — unknown ID returns `[]`

- [ ] **Step 2: Implement HistoryStore**

```swift
import Foundation
import SwiftUI

private struct HistoryStoreKey: EnvironmentKey {
    static let defaultValue: HistoryStore? = nil
}

extension EnvironmentValues {
    var historyStore: HistoryStore? {
        get { self[HistoryStoreKey.self] }
        set { self[HistoryStoreKey.self] = newValue }
    }
}

final class HistoryStore: @unchecked Sendable {
    private let cache: HistoryMetadataCache
    private let searcher: RipgrepSearcher
    private var timer: Timer?

    var isSearchAvailable: Bool { searcher.isAvailable }

    init(claudeDir: URL? = nil, cacheFileURL: URL? = nil) {
        let dir = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude")
        self.cache = HistoryMetadataCache(claudeDir: dir, cacheFileURL: cacheFileURL)
        self.searcher = RipgrepSearcher(claudeDir: dir)
    }

    func sessions(for scope: SearchScope) -> [SessionSummary] {
        cache.sessions(for: scope)
    }

    func searchSessions(query: String, scope: SearchScope) async -> [SessionSummary] {
        let matchingPaths = await searcher.search(query: query, scope: scope)
        // Map paths to SessionSummary via cache.session(forFilePath:)
        // Sort by modifiedAt descending
    }

    func messages(forSession sessionId: String) async -> [SessionMessage] {
        guard let fileURL = cache.filePath(forSessionId: sessionId) else { return [] }
        return await Task.detached {
            guard let (parsed, _) = try? JSONLParser.parseFile(at: fileURL, fromOffset: 0) else { return [] }
            return parsed.enumerated().map { (i, msg) in
                SessionMessage(id: i, sessionId: sessionId, uuid: msg.uuid,
                    type: msg.type, timestamp: msg.timestamp, messageIndex: i,
                    textContent: msg.textContent, toolCalls: msg.toolCalls,
                    searchableText: msg.searchableText)
            }
        }.value
    }

    func refresh() async {
        await Task.detached { [cache] in
            cache.load()
            cache.scan()
            cache.save()
        }.value
    }

    func startWatching() {
        stopWatching()
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { await self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    static func encodePath(_ path: String) -> String {
        path.replacingOccurrences(of: "/", with: "-")
    }
}
```

---

## Task 5: Update Views

**Files:**
- Modify: `Tempest/History/Views/HistoryViewerView.swift`
- Modify: `Tempest/History/Views/SessionListView.swift`
- Modify: `Tempest/History/Views/MessageStreamView.swift`

- [ ] **Step 1: Update HistoryViewerView**

Change `let database: HistoryDatabase` → `let store: HistoryStore`.

Replace `computeInitialScope()`:
```swift
private func computeInitialScope() {
    guard let workspacePath else {
        searchScope = .allProjects
        return
    }
    searchScope = .project(path: HistoryStore.encodePath(workspacePath))
}
```

Replace `loadSessions()`:
```swift
private func loadSessions() async {
    let query = searchQuery
    let scope = searchScope
    let s = store

    let result: [SessionSummary]
    if query.isEmpty {
        result = s.sessions(for: scope)
    } else {
        result = await s.searchSessions(query: query, scope: scope)
    }
    sessions = result

    if let selected = selectedSessionId, !result.contains(where: { $0.id == selected }) {
        selectedSessionId = nil
        messages = []
    }
}
```

Replace `selectSession()`:
```swift
private func selectSession(_ id: String) {
    selectedSessionId = id
    let s = store
    Task {
        let msgs = await s.messages(forSession: id)
        messages = msgs
    }
}
```

Add 300ms search debounce (replaces existing `.onChange(of: searchQuery)` handler; keep the `.onChange(of: searchScope)` handler as-is):
```swift
@State private var searchTask: Task<Void, Never>?

.onChange(of: searchQuery) { _, _ in
    searchTask?.cancel()
    searchTask = Task {
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled else { return }
        await loadSessions()
    }
}
.onChange(of: searchScope) { _, _ in
    Task { await loadSessions() }
}
```

Add ripgrep-unavailable message when searching without rg.

- [ ] **Step 2: Update SessionListView**

Remove message count display (lines 90-94).

Add `projectScope: SearchScope?` parameter. Update scope buttons:
```swift
let projectScope: SearchScope?
// ...
if let projectScope {
    scopeButton(label: "Current Project", targetScope: projectScope)
}
scopeButton(label: "All Projects", targetScope: .allProjects)
```

Update **both** callers in `HistoryViewerView` (wide layout ~line 38 and narrow layout ~line 92) to pass `projectScope`:
```swift
SessionListView(
    sessions: sessions,
    selectedSessionId: selectedSessionId,
    projectScope: workspacePath.map { .project(path: HistoryStore.encodePath($0)) },
    searchQuery: $searchQuery,
    searchScope: $searchScope,
    onSelectSession: { ... }
)
```

- [ ] **Step 3: Update MessageStreamView**

Remove lines 208-212 (`summary.messageCount` display in session header).

---

## Task 6: Update App Initialization

**Files:**
- Modify: `Tempest/Views/PaneView.swift`
- Modify: `Tempest/TempestApp.swift`

- [ ] **Step 1: Update PaneView.swift**

Line 50: `@Environment(\.historyStore) private var historyStore`

Lines 78-86:
```swift
if tab.kind == .historyViewer {
    if let store = historyStore {
        HistoryViewerView(store: store, workspacePath: workspacePath)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(tab.id)
    } else {
        Text("History store not available")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
```

- [ ] **Step 2: Update TempestApp.swift**

Replace lines 67-68:
```swift
@State private var historyStore: HistoryStore?
```

Replace line 82:
```swift
.environment(\.historyStore, historyStore)
```

Replace lines 100-111:
```swift
let store = HistoryStore()
historyStore = store
Task.detached {
    await store.refresh()
    await MainActor.run { store.startWatching() }
}
```

- [ ] **Step 3: Build and run all tests**

```bash
xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20
```

Expected: All new tests pass. Old tests that reference deleted types will fail — that's expected, they get removed in Task 7.

- [ ] **Step 4: Commit**

```bash
jj describe -m "Replace SQLite chat history backend with ripgrep-based approach"
jj new
```

---

## Task 7: Remove Old Files

**Files to delete:**
- `Tempest/History/HistoryDatabase.swift`
- `Tempest/History/HistorySyncEngine.swift`
- `TempestTests/History/HistorySyncEngineTests.swift`
- `TempestTests/History/HistoryIntegrationTests.swift`

Note: `TempestTests/History/HistoryDatabaseTests.swift` was already renamed to `HistoryModelTests.swift` in Task 1.

- [ ] **Step 1: Delete files**

```bash
rm Tempest/History/HistoryDatabase.swift
rm Tempest/History/HistorySyncEngine.swift
rm TempestTests/History/HistorySyncEngineTests.swift
rm TempestTests/History/HistoryIntegrationTests.swift
```

- [ ] **Step 2: Build and test**

```bash
xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20
```

Expected: All tests pass. No remaining references to deleted types.

- [ ] **Step 3: Commit**

```bash
jj describe -m "Remove old SQLite history backend files"
jj new
```

---

## Task 8: End-to-End Integration Test

**Files:**
- Modify: `TempestTests/History/HistoryStoreTests.swift`

- [ ] **Step 1: Write integration test**

```swift
func testFullPipeline_BrowseSearchRetrieve() async throws {
    // 1. Create project structure with JSONL fixture
    // 2. Create store with custom claudeDir + cacheFileURL
    // 3. store.refresh()
    // 4. Assert sessions(for: .allProjects) returns correct session
    // 5. Assert sessions(for: .project(path:)) scoping works
    // 6. If rg available: assert searchSessions finds matches
    // 7. Assert messages(forSession:) returns correct parsed messages
    // 8. Assert message IDs are sequential indices 0, 1, 2...
}
```

See spec for full fixture data format.

- [ ] **Step 2: Run and verify**

```bash
xcodebuild test -scheme Tempest -only-testing TempestTests/HistoryStoreTests -destination 'platform=macOS' 2>&1 | tail -20
```

- [ ] **Step 3: Commit**

```bash
jj describe -m "Add integration tests for ripgrep history backend"
jj new
```

---

## Verification

After all tasks complete:

1. **All tests pass:** `xcodebuild test -scheme Tempest -destination 'platform=macOS'`
2. **App launches:** Open in Xcode, run, verify no crash
3. **History tab works:** Open a history viewer tab, verify sessions load from metadata cache
4. **Search works:** Type a query, verify ripgrep returns results (requires `rg` installed)
5. **Session viewing works:** Click a session, verify messages render correctly
6. **No SQLite references remain:** `grep -r "SQLite\|sqlite3\|HistoryDatabase\|HistorySyncEngine" Tempest/` returns nothing

## Pitfalls

1. **Swift 6 Sendable:** All new types use `@unchecked Sendable` with `NSLock`, matching existing pattern
2. **rg not in CI:** Guard search tests with `XCTSkipUnless(searcher.isAvailable)`
3. **File path matching:** Use `URL.standardizedFileURL` when storing paths — rg output must match cache keys exactly
4. **Large first-scan:** ~10K sessions × stat + 20 lines each ≈ a few seconds. Runs on background thread, UI not blocked
5. **Scope button bug:** Current code hardcodes `.project(id: 0)`. Fixed in Task 5 by passing `projectScope` param
