# Chat History Viewer Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Chat History Viewer that reads Claude Code session JSONL files, indexes them in SQLite with FTS5, and presents them in a reusable SwiftUI view integrated as a new Tempest tab type.

**Architecture:** SQLite database with FTS5 for persistent search indexing. A sync engine parses JSONL files and maintains the index. A reusable SwiftUI view layer presents sessions and messages with responsive layout. Integrated into Tempest's tab system as a new `.historyViewer` tab kind.

**Tech Stack:** Swift 6, SwiftUI, SQLite (via C API), macOS 14+, XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-22-chat-history-viewer-design.md`

---

## File Structure

### New Files — Data Layer

| File | Responsibility |
|------|---------------|
| `Tempest/History/HistoryModels.swift` | `SessionSummary`, `SessionMessage`, `ToolCallInfo`, `SearchScope` types |
| `Tempest/History/HistoryDatabase.swift` | SQLite wrapper: schema, inserts, FTS5 queries, search |
| `Tempest/History/HistorySyncEngine.swift` | JSONL parsing, reconciliation, file watching, incremental appends |
| `Tempest/History/JSONLParser.swift` | JSONL line parsing and searchable text extraction |

### New Files — View Layer

| File | Responsibility |
|------|---------------|
| `Tempest/History/Views/HistoryViewerView.swift` | Top-level view with responsive layout switch |
| `Tempest/History/Views/SessionListView.swift` | Filterable session list with search bar and scope toggle |
| `Tempest/History/Views/MessageStreamView.swift` | Message rendering with expand/collapse and search highlights |
| `Tempest/History/Views/ToolCallView.swift` | Collapsed/expanded tool call rendering |

### New Files — Tests

| File | Responsibility |
|------|---------------|
| `TempestTests/History/HistoryDatabaseTests.swift` | Schema, inserts, FTS5 queries, search ranking |
| `TempestTests/History/JSONLParserTests.swift` | JSONL parsing, searchable text extraction |
| `TempestTests/History/HistorySyncEngineTests.swift` | Reconciliation, incremental appends, deletion |
| `TempestTests/History/Fixtures/` | Directory for test JSONL fixture files |

### Modified Files

| File | Change |
|------|--------|
| `Tempest/Models/PaneNode.swift` | Add `.historyViewer` to `PaneTabKind`, update `PaneTab` to support non-terminal tabs |
| `Tempest/Session/SessionStateManager.swift` | Add `.historyViewer` to `PaneTabKindState`, handle history viewer persistence |
| `Tempest/Views/PaneView.swift` | Render `HistoryViewerView` for history viewer tabs |
| `Tempest/TempestApp.swift` | Add menu item, notification, initialize `HistoryDatabase` + `HistorySyncEngine` |
| `Tempest/Views/WorkspaceDetailView.swift` | Handle `.chatHistoryRequested` notification |

---

## Task 1: History Models

**Files:**
- Create: `Tempest/History/HistoryModels.swift`
- Test: `TempestTests/History/HistoryDatabaseTests.swift` (model encoding tests)

- [ ] **Step 1: Write model tests**

Create `TempestTests/History/HistoryDatabaseTests.swift`:

```swift
import XCTest
@testable import Tempest

final class HistoryDatabaseTests: XCTestCase {

    func testSearchScopeEncoding() {
        let scope = SearchScope.project(id: 1)
        if case .project(let id) = scope {
            XCTAssertEqual(id, 1)
        }

        let allScope = SearchScope.allProjects
        if case .allProjects = allScope {
            // pass
        } else {
            XCTFail("Expected allProjects")
        }
    }

    func testSessionSummaryInit() {
        let summary = SessionSummary(
            id: "abc-123",
            projectId: 1,
            summary: "Fix auth",
            firstPrompt: "The auth is broken",
            messageCount: 42,
            createdAt: "2026-03-22T10:00:00Z",
            modifiedAt: "2026-03-22T11:00:00Z",
            gitBranch: "feature/auth"
        )
        XCTAssertEqual(summary.id, "abc-123")
        XCTAssertEqual(summary.displayTitle, "Fix auth")
    }

    func testSessionSummaryFallsBackToFirstPrompt() {
        let summary = SessionSummary(
            id: "abc-123",
            projectId: 1,
            summary: nil,
            firstPrompt: "Help me fix this",
            messageCount: 5,
            createdAt: nil,
            modifiedAt: nil,
            gitBranch: nil
        )
        XCTAssertEqual(summary.displayTitle, "Help me fix this")
    }

    func testToolCallInfoInit() {
        let tool = ToolCallInfo(name: "Bash", inputSummary: "git status")
        XCTAssertEqual(tool.name, "Bash")
        XCTAssertEqual(tool.inputSummary, "git status")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `just test-unit`
Expected: Compilation error — `SessionSummary`, `SearchScope`, `ToolCallInfo` not defined.

- [ ] **Step 3: Implement models**

Create `Tempest/History/HistoryModels.swift`:

```swift
import Foundation

/// A Claude Code session summary for the history viewer.
/// Distinct from the existing `Session` model which represents running terminal sessions.
struct SessionSummary: Identifiable, Sendable {
    let id: String  // Claude Code session UUID
    let projectId: Int
    let summary: String?
    let firstPrompt: String?
    let messageCount: Int?
    let createdAt: String?
    let modifiedAt: String?
    let gitBranch: String?

    var displayTitle: String {
        summary ?? firstPrompt ?? "Untitled Session"
    }
}

/// A single message from a Claude Code session.
struct SessionMessage: Identifiable, Sendable {
    let id: Int  // SQLite rowid
    let sessionId: String
    let uuid: String?
    let type: String  // "user", "assistant", "system"
    let timestamp: String?
    let messageIndex: Int
    let textContent: String?
    let toolCalls: [ToolCallInfo]
    let searchableText: String?
}

/// Summary of a single tool call within an assistant message.
struct ToolCallInfo: Sendable, Codable {
    let name: String
    let inputSummary: String
    let fullInput: String?
    let output: String?

    init(name: String, inputSummary: String, fullInput: String? = nil, output: String? = nil) {
        self.name = name
        self.inputSummary = inputSummary
        self.fullInput = fullInput
        self.output = output
    }
}

/// Search scope for history queries.
enum SearchScope: Sendable {
    case project(id: Int)
    case allProjects
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `just test-unit`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat(history): add data models for chat history viewer"
jj new
```

---

## Task 2: SQLite Database Layer

**Files:**
- Create: `Tempest/History/HistoryDatabase.swift`
- Test: `TempestTests/History/HistoryDatabaseTests.swift` (extend)

- [ ] **Step 1: Write database tests**

Add to `TempestTests/History/HistoryDatabaseTests.swift`:

```swift
final class HistoryDatabaseSchemaTests: XCTestCase {

    var db: HistoryDatabase!

    override func setUp() async throws {
        // In-memory database for testing
        db = try HistoryDatabase(path: ":memory:")
    }

    override func tearDown() {
        db = nil
    }

    func testSchemaCreation() throws {
        // Should not throw — schema is created in init
        let sessions = try db.sessions(for: .allProjects)
        XCTAssertTrue(sessions.isEmpty)
    }

    func testInsertAndQueryProject() throws {
        let projectId = try db.insertProject(path: "/Users/test/repo", encodedPath: "-Users-test-repo")
        XCTAssertEqual(projectId, 1)

        let projectId2 = try db.insertProject(path: "/Users/test/repo", encodedPath: "-Users-test-repo")
        XCTAssertEqual(projectId2, 1, "Should return existing ID for duplicate path")
    }

    func testInsertAndQuerySession() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: "Fix bug",
            firstPrompt: "Help", messageCount: 10, createdAt: "2026-03-22T10:00:00Z",
            modifiedAt: "2026-03-22T11:00:00Z", gitBranch: "main",
            sourceFile: "/path/to/file.jsonl", sourceMtime: 1000.0
        )

        let sessions = try db.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].id, "sess-1")
        XCTAssertEqual(sessions[0].summary, "Fix bug")
    }

    func testInsertAndQueryMessages() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: nil,
            firstPrompt: nil, messageCount: 0, createdAt: nil,
            modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path.jsonl", sourceMtime: 1000.0
        )

        try db.insertMessages([
            (sessionId: "sess-1", uuid: "u1", type: "user", timestamp: "2026-03-22T10:00:00Z",
             messageIndex: 0, textContent: "Fix the auth bug", toolCalls: "[]",
             searchableText: "Fix the auth bug"),
            (sessionId: "sess-1", uuid: "u2", type: "assistant", timestamp: "2026-03-22T10:00:01Z",
             messageIndex: 1, textContent: "Let me look at auth.ts", toolCalls: "[{\"name\":\"Read\",\"inputSummary\":\"src/auth.ts\"}]",
             searchableText: "Let me look at auth.ts Read src/auth.ts"),
        ])

        let messages = try db.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].type, "user")
        XCTAssertEqual(messages[1].toolCalls.count, 1)
        XCTAssertEqual(messages[1].toolCalls[0].name, "Read")
    }

    func testFTS5Search() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: "Auth fix",
            firstPrompt: "Fix auth", messageCount: 2, createdAt: "2026-03-22T10:00:00Z",
            modifiedAt: nil, gitBranch: "main",
            sourceFile: "/path.jsonl", sourceMtime: 1000.0
        )
        try db.insertMessages([
            (sessionId: "sess-1", uuid: "u1", type: "user", timestamp: nil,
             messageIndex: 0, textContent: "Fix the authentication middleware",
             toolCalls: "[]", searchableText: "Fix the authentication middleware"),
        ])

        let results = try db.searchSessions(query: "authentication", scope: .allProjects)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].id, "sess-1")
    }

    func testFTS5PrefixSearch() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: nil,
            firstPrompt: nil, messageCount: 1, createdAt: nil,
            modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path.jsonl", sourceMtime: 1000.0
        )
        try db.insertMessages([
            (sessionId: "sess-1", uuid: "u1", type: "user", timestamp: nil,
             messageIndex: 0, textContent: "authentication", toolCalls: "[]",
             searchableText: "authentication"),
        ])

        let results = try db.searchSessions(query: "auth*", scope: .allProjects)
        XCTAssertEqual(results.count, 1)
    }

    func testSearchScopeFiltering() throws {
        let proj1 = try db.insertProject(path: "/Users/test/proj1", encodedPath: "-Users-test-proj1")
        let proj2 = try db.insertProject(path: "/Users/test/proj2", encodedPath: "-Users-test-proj2")

        try db.insertSession(
            id: "sess-1", projectId: proj1, summary: "Proj1 session",
            firstPrompt: nil, messageCount: 1, createdAt: nil,
            modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path1.jsonl", sourceMtime: 1000.0
        )
        try db.insertSession(
            id: "sess-2", projectId: proj2, summary: "Proj2 session",
            firstPrompt: nil, messageCount: 1, createdAt: nil,
            modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path2.jsonl", sourceMtime: 1000.0
        )
        try db.insertMessages([
            (sessionId: "sess-1", uuid: nil, type: "user", timestamp: nil,
             messageIndex: 0, textContent: "hello world", toolCalls: "[]",
             searchableText: "hello world"),
            (sessionId: "sess-2", uuid: nil, type: "user", timestamp: nil,
             messageIndex: 0, textContent: "hello world", toolCalls: "[]",
             searchableText: "hello world"),
        ])

        let allResults = try db.searchSessions(query: "hello", scope: .allProjects)
        XCTAssertEqual(allResults.count, 2)

        let proj1Results = try db.searchSessions(query: "hello", scope: .project(id: proj1))
        XCTAssertEqual(proj1Results.count, 1)
        XCTAssertEqual(proj1Results[0].id, "sess-1")
    }

    func testDeletedSessionsExcluded() throws {
        let projectId = try db.insertProject(path: "/Users/test", encodedPath: "-Users-test")
        try db.insertSession(
            id: "sess-1", projectId: projectId, summary: "Active",
            firstPrompt: nil, messageCount: 1, createdAt: nil,
            modifiedAt: nil, gitBranch: nil,
            sourceFile: "/path.jsonl", sourceMtime: 1000.0
        )
        try db.markSessionDeleted(id: "sess-1")

        let sessions = try db.sessions(for: .allProjects)
        XCTAssertTrue(sessions.isEmpty)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `just test-unit`
Expected: Compilation error — `HistoryDatabase` not defined.

- [ ] **Step 3: Implement HistoryDatabase**

Create `Tempest/History/HistoryDatabase.swift`. This wraps SQLite's C API directly (no third-party dependency). The file should implement:

- `init(path:)` — opens/creates SQLite DB, runs `CREATE TABLE IF NOT EXISTS` for all tables including FTS5
- `insertProject(path:encodedPath:)` — `INSERT OR IGNORE`, returns the row ID (existing or new)
- `insertSession(...)` — inserts or updates a session row
- `insertMessages(...)` — batch inserts messages within a transaction, also inserts into `messages_fts`
- `sessions(for:)` — query sessions, filtered by scope, ordered by `modified_at DESC`, excluding `is_deleted = 1`
- `messages(forSession:)` — query messages for a session, ordered by `message_index`
- `searchSessions(query:scope:)` — FTS5 MATCH query, returns matching `SessionSummary` list ranked by BM25
- `searchMessages(query:sessionId:)` — FTS5 MATCH within a session, returns matching `SessionMessage` list
- `markSessionDeleted(id:)` — sets `is_deleted = 1`
- `updateSessionOffset(id:mtime:offset:)` — updates sync tracking fields
- `sessionSyncState(sourceFile:)` — returns `(mtime, offset)` for a source file, or nil if not tracked

Key implementation notes:
- Use `sqlite3_open_v2` with `SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE`
- Batch inserts: `BEGIN TRANSACTION`, loop with prepared statement, `COMMIT`
- FTS5 inserts: `INSERT INTO messages_fts(rowid, searchable_text) VALUES (?, ?)`
- Tool calls stored as JSON string in `messages.tool_calls`, decoded to `[ToolCallInfo]` when querying
- All methods are synchronous — callers run them on background threads

- [ ] **Step 4: Run tests to verify they pass**

Run: `just test-unit`
Expected: All database tests pass.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat(history): add SQLite database layer with FTS5 search"
jj new
```

---

## Task 3: JSONL Parser

**Files:**
- Create: `Tempest/History/JSONLParser.swift`
- Create: `TempestTests/History/JSONLParserTests.swift`
- Create: `TempestTests/History/Fixtures/` (directory)

- [ ] **Step 1: Create test fixture files**

Create `TempestTests/History/Fixtures/sample-session.jsonl` with representative data (one line per JSON object):

```jsonl
{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":"Fix the auth bug"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"test-session-1","version":"2.1.63","gitBranch":"main","cwd":"/Users/test/repo"}
{"parentUuid":"u1","isSidechain":false,"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Let me look at the code."},{"type":"tool_use","id":"tool1","name":"Read","input":{"file_path":"src/auth.ts"}},{"type":"tool_use","id":"tool2","name":"Bash","input":{"command":"git log --oneline -3","description":"Recent commits"}}]},"uuid":"u2","timestamp":"2026-03-22T10:00:01Z","sessionId":"test-session-1","requestId":"req1"}
{"type":"queue-operation","operation":"enqueue","timestamp":"2026-03-22T10:00:02Z","sessionId":"test-session-1"}
{"parentUuid":"u2","isSidechain":false,"type":"system","subtype":"info","content":"System message","level":"info","timestamp":"2026-03-22T10:00:03Z","uuid":"u3","sessionId":"test-session-1"}
{"type":"progress","data":{"type":"hook_progress"},"timestamp":"2026-03-22T10:00:04Z","sessionId":"test-session-1","uuid":"u4"}
{"type":"file-history-snapshot","messageId":"m1","snapshot":{"files":{}},"isSnapshotUpdate":false}
```

- [ ] **Step 2: Write parser tests**

Create `TempestTests/History/JSONLParserTests.swift`:

```swift
import XCTest
@testable import Tempest

final class JSONLParserTests: XCTestCase {

    func testParseUserMessage() throws {
        let line = """
        {"type":"user","message":{"role":"user","content":"Fix the auth bug"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        """
        let result = try JSONLParser.parseLine(line)
        guard case .message(let msg) = result else {
            XCTFail("Expected .message"); return
        }
        XCTAssertEqual(msg.type, "user")
        XCTAssertEqual(msg.textContent, "Fix the auth bug")
        XCTAssertEqual(msg.searchableText, "Fix the auth bug")
        XCTAssertTrue(msg.toolCalls.isEmpty)
    }

    func testParseAssistantWithToolCalls() throws {
        let line = """
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Looking at it."},{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"src/auth.ts"}},{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"git status","description":"Check status"}}]},"uuid":"u2","timestamp":"2026-03-22T10:00:01Z","sessionId":"sess-1"}
        """
        let result = try JSONLParser.parseLine(line)
        guard case .message(let msg) = result else {
            XCTFail("Expected .message"); return
        }
        XCTAssertEqual(msg.type, "assistant")
        XCTAssertEqual(msg.textContent, "Looking at it.")
        XCTAssertEqual(msg.toolCalls.count, 2)
        XCTAssertEqual(msg.toolCalls[0].name, "Read")
        XCTAssertEqual(msg.toolCalls[0].inputSummary, "src/auth.ts")
        XCTAssertEqual(msg.toolCalls[1].name, "Bash")
        XCTAssertEqual(msg.toolCalls[1].inputSummary, "git status")
        XCTAssertTrue(msg.searchableText!.contains("Read"))
        XCTAssertTrue(msg.searchableText!.contains("src/auth.ts"))
    }

    func testSkipsNoiseTypes() throws {
        let queueOp = """
        {"type":"queue-operation","operation":"enqueue","timestamp":"2026-03-22T10:00:02Z","sessionId":"sess-1"}
        """
        let result = try JSONLParser.parseLine(queueOp)
        guard case .skipped = result else {
            XCTFail("Expected .skipped for queue-operation"); return
        }

        let progress = """
        {"type":"progress","data":{},"timestamp":"2026-03-22T10:00:04Z"}
        """
        let result2 = try JSONLParser.parseLine(progress)
        guard case .skipped = result2 else {
            XCTFail("Expected .skipped for progress"); return
        }
    }

    func testMalformedLineReturnsSkipped() {
        let result = try? JSONLParser.parseLine("not json at all {{{")
        XCTAssertNil(result, "Should throw on malformed JSON")
    }

    func testToolSummaryExtraction() {
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "Bash", input: ["command": "git log", "description": "test"]), "git log")
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "Read", input: ["file_path": "/src/main.swift"]), "/src/main.swift")
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "Grep", input: ["pattern": "TODO", "path": "."]), "TODO")
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "Edit", input: ["file_path": "/src/main.swift", "old_string": "foo", "new_string": "bar"]), "/src/main.swift")
        XCTAssertEqual(JSONLParser.extractToolSummary(name: "UnknownTool", input: ["key": "value"]), "UnknownTool key")
    }

    func testParseSessionFile() throws {
        let fixturePath = Bundle(for: type(of: self))
            .path(forResource: "sample-session", ofType: "jsonl", inDirectory: "Fixtures")
            ?? Bundle(for: type(of: self)).path(forResource: "sample-session", ofType: "jsonl")

        // If fixture not found as resource, read from known path
        let url: URL
        if let fixturePath {
            url = URL(fileURLWithPath: fixturePath)
        } else {
            // Fallback: construct from test bundle
            let testBundle = Bundle(for: type(of: self))
            url = testBundle.bundleURL
                .deletingLastPathComponent()
                .appendingPathComponent("TempestTests/History/Fixtures/sample-session.jsonl")
        }

        let messages = try JSONLParser.parseFile(at: url, fromOffset: 0)
        // 6 lines total: user, assistant, queue-op (skip), system, progress (skip), file-history (skip)
        XCTAssertEqual(messages.parsed.count, 3, "Should have user + assistant + system")
        XCTAssertEqual(messages.parsed[0].type, "user")
        XCTAssertEqual(messages.parsed[1].type, "assistant")
        XCTAssertEqual(messages.parsed[2].type, "system")
        XCTAssertGreaterThan(messages.endOffset, 0)
    }
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `just test-unit`
Expected: Compilation error — `JSONLParser` not defined.

- [ ] **Step 4: Implement JSONLParser**

Create `Tempest/History/JSONLParser.swift`:

The parser should:
- Define `ParseResult` enum: `.message(ParsedMessage)` or `.skipped`
- `ParsedMessage` is a struct with: `type`, `uuid`, `timestamp`, `sessionId`, `gitBranch`, `textContent`, `toolCalls: [ToolCallInfo]`, `searchableText`
- `parseLine(_ line: String) throws -> ParseResult` — deserializes JSON, checks `type` field, skips noise types, extracts content
- `extractToolSummary(name:input:) -> String` — per-tool extraction logic:
  - `Bash` → `input["command"]`
  - `Read` → `input["file_path"]`
  - `Grep` → `input["pattern"]`
  - `Edit` → `input["file_path"]`
  - `Write` → `input["file_path"]`
  - Default → `"ToolName key1 key2"`
- `parseFile(at:fromOffset:) throws -> (parsed: [ParsedMessage], endOffset: Int)` — reads file from byte offset, parses each line, skips malformed lines with a warning
- `buildSearchableText(textContent:toolCalls:) -> String` — concatenates text + tool names + summaries

For user messages: `message.content` is a plain string.
For assistant messages: `message.content` is an array of blocks. Extract `text` from `{"type":"text","text":"..."}` blocks and tool calls from `{"type":"tool_use","name":"...","input":{...}}` blocks.
For system messages: content is in the top-level `content` field (not nested under `message`).

- [ ] **Step 5: Run tests to verify they pass**

Run: `just test-unit`
Expected: All parser tests pass.

- [ ] **Step 6: Commit**

```bash
jj describe -m "feat(history): add JSONL parser with tool call extraction"
jj new
```

---

## Task 4: Sync Engine

**Files:**
- Create: `Tempest/History/HistorySyncEngine.swift`
- Create: `TempestTests/History/HistorySyncEngineTests.swift`

- [ ] **Step 1: Write sync engine tests**

Create `TempestTests/History/HistorySyncEngineTests.swift`:

```swift
import XCTest
@testable import Tempest

final class HistorySyncEngineTests: XCTestCase {

    var tempDir: URL!
    var db: HistoryDatabase!

    override func setUp() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-sync-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        db = try HistoryDatabase(path: ":memory:")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        db = nil
    }

    func testInitialImportNewSession() throws {
        // Create a fake Claude projects structure
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let sessionFile = projectDir.appendingPathComponent("sess-1.jsonl")
        let line = """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        """
        try line.write(to: sessionFile, atomically: true, encoding: .utf8)

        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()

        let sessions = try db.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].id, "sess-1")

        let messages = try db.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].textContent, "Hello")
    }

    func testIncrementalAppend() throws {
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let sessionFile = projectDir.appendingPathComponent("sess-1.jsonl")
        let line1 = """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}

        """
        try line1.write(to: sessionFile, atomically: true, encoding: .utf8)

        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()

        XCTAssertEqual(try db.messages(forSession: "sess-1").count, 1)

        // Append a second message
        let line2 = """
        {"type":"user","message":{"role":"user","content":"World"},"uuid":"u2","timestamp":"2026-03-22T10:00:01Z","sessionId":"sess-1","gitBranch":"main"}

        """
        let handle = try FileHandle(forWritingTo: sessionFile)
        handle.seekToEndOfFile()
        handle.write(line2.data(using: .utf8)!)
        handle.closeFile()

        try engine.reconcile()

        XCTAssertEqual(try db.messages(forSession: "sess-1").count, 2)
    }

    func testDeletedSessionHandling() throws {
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let sessionFile = projectDir.appendingPathComponent("sess-1.jsonl")
        try """
        {"type":"user","message":{"role":"user","content":"Hello"},"uuid":"u1","sessionId":"sess-1"}
        """.write(to: sessionFile, atomically: true, encoding: .utf8)

        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()
        XCTAssertEqual(try db.sessions(for: .allProjects).count, 1)

        // Delete the file
        try FileManager.default.removeItem(at: sessionFile)
        try engine.reconcile()

        // Session should be excluded from queries
        XCTAssertEqual(try db.sessions(for: .allProjects).count, 0)
    }

    func testTruncatedFileReimport() throws {
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let sessionFile = projectDir.appendingPathComponent("sess-1.jsonl")
        let longContent = """
        {"type":"user","message":{"role":"user","content":"First"},"uuid":"u1","sessionId":"sess-1"}
        {"type":"user","message":{"role":"user","content":"Second"},"uuid":"u2","sessionId":"sess-1"}

        """
        try longContent.write(to: sessionFile, atomically: true, encoding: .utf8)

        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()
        XCTAssertEqual(try db.messages(forSession: "sess-1").count, 2)

        // Truncate to shorter content
        try """
        {"type":"user","message":{"role":"user","content":"Only"},"uuid":"u3","sessionId":"sess-1"}
        """.write(to: sessionFile, atomically: true, encoding: .utf8)

        try engine.reconcile()
        // Should have re-imported from scratch
        let messages = try db.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].textContent, "Only")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `just test-unit`
Expected: Compilation error — `HistorySyncEngine` not defined.

- [ ] **Step 3: Implement HistorySyncEngine**

Create `Tempest/History/HistorySyncEngine.swift`:

The sync engine should:
- `init(database:claudeDir:)` — takes a `HistoryDatabase` and optional Claude directory (defaults to `~/.claude`)
- `reconcile() throws` — the main reconciliation pass:
  1. Scan `claudeDir/projects/*/` for directories
  2. For each project dir, `insertProject` into DB
  3. Read `sessions-index.json` if present for metadata
  4. Scan for `*.jsonl` files
  5. For each file: check DB for existing `(mtime, offset)` via `sessionSyncState`
  6. If file is new → full parse + import
  7. If file mtime changed and size >= offset → incremental parse from offset
  8. If file mtime changed and size < offset → file truncated, delete existing messages, re-import from 0
  9. Track which session IDs were seen; mark unseen ones as deleted
- `startWatching()` — sets up `DispatchSource` file watchers on the projects directory and starts the 30-second polling timer
- `stopWatching()` — tears down watchers and timer
- Path encoding helper: `static func encodePath(_ path: String) -> String` — replaces `/` with `-`

- [ ] **Step 4: Run tests to verify they pass**

Run: `just test-unit`
Expected: All sync engine tests pass.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat(history): add sync engine with reconciliation and incremental imports"
jj new
```

---

## Task 5: Tab System Integration

**Files:**
- Modify: `Tempest/Models/PaneNode.swift:4-25`
- Modify: `Tempest/Session/SessionStateManager.swift:17-26`
- Modify: `Tempest/Views/PaneView.swift:55-89`
- Modify: `Tempest/TempestApp.swift:3-17`
- Test: `TempestTests/Session/SessionStateManagerTests.swift` (extend)
- Test: `TempestTests/Models/PaneNodeTests.swift` (extend)

- [ ] **Step 1: Write tests for new tab kind**

Add to `TempestTests/Models/PaneNodeTests.swift`:

```swift
func testHistoryViewerTabKind() {
    let tab = PaneTab(kind: .historyViewer, label: "History")
    XCTAssertEqual(tab.kind, .historyViewer)
    XCTAssertNil(tab.terminalState)
}

func testDerivedStatusIgnoresHistoryViewerTabs() {
    let historyTab = PaneTab(kind: .historyViewer, label: "History")
    let pane = Pane(tabs: [historyTab], selectedTabID: historyTab.id)
    let node = PaneNode.leaf(pane)
    XCTAssertEqual(node.derivedWorkspaceStatus, .idle, "History viewer tabs should not affect workspace status")
}
```

Add to `TempestTests/Session/SessionStateManagerTests.swift`:

```swift
func testHistoryViewerTabStatePersistence() throws {
    let tab = PaneTabState(
        kind: .historyViewer,
        label: "Chat History",
        sessionID: nil,
        historyViewerState: HistoryViewerTabState(
            selectedSessionId: "abc-123",
            searchQuery: "auth",
            searchScope: "currentProject"
        )
    )
    let data = try JSONEncoder().encode(tab)
    let decoded = try JSONDecoder().decode(PaneTabState.self, from: data)
    XCTAssertEqual(decoded.kind, .historyViewer)
    XCTAssertEqual(decoded.historyViewerState?.selectedSessionId, "abc-123")
    XCTAssertEqual(decoded.historyViewerState?.searchQuery, "auth")
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `just test-unit`
Expected: Compilation errors — `.historyViewer` not defined.

- [ ] **Step 3: Update PaneNode.swift**

In `Tempest/Models/PaneNode.swift`:

Add `.historyViewer` to `PaneTabKind`:
```swift
enum PaneTabKind {
    case claude
    case shell
    case historyViewer
}
```

Update `Pane.hasLiveClaudeTab` and `Pane.hasAnyClaudeTab` — no change needed, they already filter for `.claude` only.

Update `PaneNode.derivedWorkspaceStatus` — no change needed, it already only looks at `.claude` tabs.

- [ ] **Step 4: Update SessionStateManager.swift**

Add to `PaneTabKindState`:
```swift
enum PaneTabKindState: String, Codable {
    case claude
    case shell
    case historyViewer
}
```

Add `HistoryViewerTabState`:
```swift
struct HistoryViewerTabState: Codable {
    let selectedSessionId: String?
    let searchQuery: String?
    let searchScope: String?  // "currentProject" or "allProjects"
}
```

Update `PaneTabState` to include optional history viewer state:
```swift
struct PaneTabState: Codable {
    let kind: PaneTabKindState
    let label: String
    let sessionID: String?
    let historyViewerState: HistoryViewerTabState?

    init(kind: PaneTabKindState, label: String, sessionID: String? = nil, historyViewerState: HistoryViewerTabState? = nil) {
        self.kind = kind
        self.label = label
        self.sessionID = sessionID
        self.historyViewerState = historyViewerState
    }
}
```

Update `SessionStateManager.snapshot` to handle `.historyViewer` tabs — they don't have a terminal or session PID, just persist the kind and label.

- [ ] **Step 5: Update PaneView.swift**

In `Tempest/Views/PaneView.swift`, update the body to handle history viewer tabs. After the terminal check at line 60, add:

```swift
if let tab = pane.selectedTab {
    if tab.kind == .historyViewer {
        HistoryViewerView(
            database: HistoryViewerView.shared,
            workspacePath: nil  // Injected from parent
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(tab.id)
    } else if let state = tab.terminalState {
        // existing terminal code
    }
    // ... rest of existing code
}
```

Note: The actual `HistoryDatabase` injection will need to come from a higher level. For now, use a placeholder that will be wired up in Task 8 (app integration). Add `workspacePath` as a parameter to `PaneView` so it can pass it to `HistoryViewerView`.

- [ ] **Step 6: Add notification and menu item in TempestApp.swift**

Add notification name:
```swift
static let chatHistoryRequested = Notification.Name("chatHistoryRequested")
```

Add menu item in `CommandGroup(after: .textEditing)`:
```swift
Button("Chat History") {
    NotificationCenter.default.post(name: .chatHistoryRequested, object: nil)
}
.keyboardShortcut("h", modifiers: [.command, .shift])
```

- [ ] **Step 7: Run tests to verify they pass**

Run: `just test-unit`
Expected: All tests pass.

- [ ] **Step 8: Commit**

```bash
jj describe -m "feat(history): integrate history viewer as new tab type"
jj new
```

---

## Task 6: Session List View

**Files:**
- Create: `Tempest/History/Views/SessionListView.swift`

- [ ] **Step 1: Implement SessionListView**

Create `Tempest/History/Views/SessionListView.swift`:

```swift
import SwiftUI

struct SessionListView: View {
    let sessions: [SessionSummary]
    let selectedSessionId: String?
    let searchQuery: Binding<String>
    let searchScope: Binding<SearchScope>
    let onSelectSession: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search sessions...", text: searchQuery)
                    .textFieldStyle(.plain)
                if !searchQuery.wrappedValue.isEmpty {
                    Button(action: { searchQuery.wrappedValue = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(Color.white.opacity(0.05))

            // Scope toggle
            HStack(spacing: 4) {
                scopeButton(label: "Current Project", scope: .project(id: 0))
                scopeButton(label: "All Projects", scope: .allProjects)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            Divider()

            // Session list
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(sessions) { session in
                        sessionRow(session)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func sessionRow(_ session: SessionSummary) -> some View {
        let isSelected = session.id == selectedSessionId
        return Button(action: { onSelectSession(session.id) }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.displayTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if let date = session.modifiedAt ?? session.createdAt {
                        Text(date)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    if let count = session.messageCount {
                        Text("\(count) msgs")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    if let branch = session.gitBranch {
                        Text(branch)
                            .font(.system(size: 10))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(3)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? Color.blue.opacity(0.15) : Color.clear)
            .cornerRadius(4)
        }
        .buttonStyle(.plain)
    }

    private func scopeButton(label: String, scope: SearchScope) -> some View {
        let isActive: Bool = {
            switch (searchScope.wrappedValue, scope) {
            case (.allProjects, .allProjects): return true
            case (.project, .project): return true
            default: return false
            }
        }()
        return Button(label) {
            searchScope.wrappedValue = scope
        }
        .font(.system(size: 11))
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(isActive ? Color.accentColor : Color.white.opacity(0.05))
        .foregroundStyle(isActive ? .white : .primary)
        .cornerRadius(4)
    }
}
```

- [ ] **Step 2: Verify it compiles**

Run: `just test-unit`
Expected: Compiles successfully.

- [ ] **Step 3: Commit**

```bash
jj describe -m "feat(history): add session list view with search and scope toggle"
jj new
```

---

## Task 7: Message Stream & Tool Call Views

**Files:**
- Create: `Tempest/History/Views/MessageStreamView.swift`
- Create: `Tempest/History/Views/ToolCallView.swift`

- [ ] **Step 1: Implement ToolCallView**

Create `Tempest/History/Views/ToolCallView.swift`:

A view that shows a single tool call. Collapsed: one-line `▶ ToolName summary`. Expanded: header + input block + output block. Uses `@State private var isExpanded = false`.

- [ ] **Step 2: Implement MessageStreamView**

Create `Tempest/History/Views/MessageStreamView.swift`:

A view that takes `[SessionMessage]` and `SessionSummary`, renders:
- Session header (title, date, branch, project path, message count)
- `LazyVStack` of messages
- User messages: person icon + "YOU" + timestamp + full text
- Assistant messages: ✦ icon + "CLAUDE" + timestamp + truncated text + "Show more" + collapsed tool calls
- Uses `@State` for text expansion per message (tracking by message ID)

The ✦ icon: use `Image(systemName: "sparkle")` or render `Text("✦")` on an amber rounded rectangle.

The person icon: use `Image(systemName: "person.fill")` on an accent-colored rounded rectangle.

Both icons 18pt, cornerRadius 4.

- [ ] **Step 3: Verify it compiles**

Run: `just test-unit`
Expected: Compiles successfully.

- [ ] **Step 4: Commit**

```bash
jj describe -m "feat(history): add message stream and tool call views"
jj new
```

---

## Task 8: History Viewer View & App Integration

**Files:**
- Create: `Tempest/History/Views/HistoryViewerView.swift`
- Modify: `Tempest/TempestApp.swift`
- Modify: `Tempest/Views/WorkspaceDetailView.swift`

- [ ] **Step 1: Implement HistoryViewerView**

Create `Tempest/History/Views/HistoryViewerView.swift`:

Top-level view that:
- Takes `HistoryDatabase` and `workspacePath: String?`
- Uses `GeometryReader` to check width
- If width >= 600: `HStack` with `SessionListView` (280pt) + `MessageStreamView`
- If width < 600: navigation stack — session list, push to message stream, back button
- Manages `@State`: selected session ID, search query, search scope, loaded sessions, loaded messages
- On search query change (debounced 150ms): queries `database.searchSessions`
- On session selection: queries `database.messages(forSession:)`
- Computes current project scope by encoding `workspacePath`

- [ ] **Step 2: Wire up HistoryDatabase in TempestApp.swift**

Add `@State private var historyDatabase: HistoryDatabase?` and `@State private var historySyncEngine: HistorySyncEngine?` to `TempestApp`.

In the `.task` block, after loading repos:
```swift
// Initialize history database
do {
    let db = try HistoryDatabase()  // uses default path
    let engine = HistorySyncEngine(database: db)
    historyDatabase = db
    historySyncEngine = engine
    Task.detached {
        try? engine.reconcile()
        await MainActor.run { engine.startWatching() }
    }
} catch {
    print("[History] Failed to initialize: \(error)")
}
```

Pass `historyDatabase` through to `ContentView` → `WorkspaceDetailView` → `PaneView` so it can be injected into `HistoryViewerView`.

- [ ] **Step 3: Handle `.chatHistoryRequested` notification in WorkspaceDetailView**

Add an `.onReceive` for `.chatHistoryRequested` that creates a new `PaneTab` with `kind: .historyViewer` and adds it to the active pane.

- [ ] **Step 4: Verify it compiles and builds**

Run: `just build`
Expected: Build succeeds.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat(history): wire up history viewer with app integration"
jj new
```

---

## Task 9: Session Persistence for History Viewer Tabs

**Files:**
- Modify: `Tempest/Session/SessionStateManager.swift`
- Modify: `Tempest/Views/WorkspaceDetailView.swift`
- Test: `TempestTests/Session/SessionStateManagerTests.swift` (extend)

- [ ] **Step 1: Write persistence round-trip test**

Add to `SessionStateManagerTests.swift`:

```swift
func testHistoryViewerTabRoundTrip() throws {
    let tab = PaneTabState(
        kind: .historyViewer,
        label: "Chat History",
        historyViewerState: HistoryViewerTabState(
            selectedSessionId: "sess-abc",
            searchQuery: "auth middleware",
            searchScope: "currentProject"
        )
    )
    let pane = PaneState(tabs: [tab], selectedTabIndex: 0)
    let tree = PaneNodeState.leaf(pane)
    let wps = WorkspacePaneState(workspacePath: "/test", paneTree: tree)
    let state = SessionState(version: 1, savedAt: Date(), selectedWorkspacePath: "/test", workspaces: ["/test": wps])

    let mgr = SessionStateManager(directory: FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID())"))
    try mgr.save(state)
    let loaded = mgr.load()

    XCTAssertNotNil(loaded)
    if case .leaf(let pane) = loaded?.workspaces["/test"]?.paneTree {
        XCTAssertEqual(pane.tabs[0].kind, .historyViewer)
        XCTAssertEqual(pane.tabs[0].historyViewerState?.selectedSessionId, "sess-abc")
        XCTAssertEqual(pane.tabs[0].historyViewerState?.searchQuery, "auth middleware")
    } else {
        XCTFail("Expected leaf node")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `just test-unit`
Expected: Should fail if `HistoryViewerTabState` isn't being encoded/decoded yet.

- [ ] **Step 3: Implement restore logic**

Update the session restore flow in `WorkspaceDetailView` to handle `.historyViewer` tabs:
- When restoring tabs, if `kind == .historyViewer`, create a `PaneTab` with `.historyViewer` kind
- Apply `HistoryViewerTabState` (selected session, search query, scope) to the `HistoryViewerView` on appear

Update `SessionStateManager.snapshot` to capture history viewer state:
- For `.historyViewer` tabs, create `PaneTabState` with the history viewer's current state

- [ ] **Step 4: Run tests to verify they pass**

Run: `just test-unit`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat(history): add session persistence for history viewer tabs"
jj new
```

---

## Task 10: End-to-End Integration Test

**Files:**
- Create: `TempestTests/History/HistoryIntegrationTests.swift`

- [ ] **Step 1: Write integration test**

Create `TempestTests/History/HistoryIntegrationTests.swift`:

```swift
import XCTest
@testable import Tempest

final class HistoryIntegrationTests: XCTestCase {

    var tempDir: URL!

    override func setUp() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tempest-integration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testFullPipeline_ImportSearchRetrieve() throws {
        // 1. Create fake Claude project structure
        let projectDir = tempDir.appendingPathComponent("projects/-Users-test-myapp")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        // Write sessions-index.json
        let indexContent = """
        {"version":1,"entries":[{"sessionId":"sess-1","fullPath":"\(projectDir.path)/sess-1.jsonl","summary":"Fix authentication","messageCount":3,"created":"2026-03-22T10:00:00Z","modified":"2026-03-22T11:00:00Z","gitBranch":"main"}],"originalPath":"/Users/test/myapp"}
        """
        try indexContent.write(to: projectDir.appendingPathComponent("sessions-index.json"), atomically: true, encoding: .utf8)

        // Write session JSONL
        let sessionContent = """
        {"type":"user","message":{"role":"user","content":"Fix the authentication middleware"},"uuid":"u1","timestamp":"2026-03-22T10:00:00Z","sessionId":"sess-1","gitBranch":"main"}
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"I'll look at the auth code."},{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"src/auth.ts"}}]},"uuid":"u2","timestamp":"2026-03-22T10:00:01Z","sessionId":"sess-1"}
        {"type":"user","message":{"role":"user","content":"Can you fix the token validation?"},"uuid":"u3","timestamp":"2026-03-22T10:00:02Z","sessionId":"sess-1"}
        """
        try sessionContent.write(to: projectDir.appendingPathComponent("sess-1.jsonl"), atomically: true, encoding: .utf8)

        // 2. Import
        let db = try HistoryDatabase(path: ":memory:")
        let engine = HistorySyncEngine(database: db, claudeDir: tempDir)
        try engine.reconcile()

        // 3. Verify sessions
        let sessions = try db.sessions(for: .allProjects)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].summary, "Fix authentication")

        // 4. Search
        let searchResults = try db.searchSessions(query: "authentication", scope: .allProjects)
        XCTAssertEqual(searchResults.count, 1)

        let tokenResults = try db.searchSessions(query: "token validation", scope: .allProjects)
        XCTAssertEqual(tokenResults.count, 1)

        let noResults = try db.searchSessions(query: "nonexistent_term_xyz", scope: .allProjects)
        XCTAssertTrue(noResults.isEmpty)

        // 5. Retrieve messages
        let messages = try db.messages(forSession: "sess-1")
        XCTAssertEqual(messages.count, 3)
        XCTAssertEqual(messages[0].type, "user")
        XCTAssertEqual(messages[1].type, "assistant")
        XCTAssertEqual(messages[1].toolCalls.count, 1)
        XCTAssertEqual(messages[1].toolCalls[0].name, "Read")

        // 6. Scope filtering
        let proj = try db.sessions(for: .allProjects)
        let projectId = proj[0].projectId
        let scopedResults = try db.searchSessions(query: "authentication", scope: .project(id: projectId))
        XCTAssertEqual(scopedResults.count, 1)
    }
}
```

- [ ] **Step 2: Run integration test**

Run: `just test-unit`
Expected: All tests pass.

- [ ] **Step 3: Commit**

```bash
jj describe -m "test(history): add end-to-end integration test for import-search pipeline"
jj new
```

---

## Task 11: Final Build Verification

- [ ] **Step 1: Run full test suite**

Run: `just test-unit`
Expected: All tests pass.

- [ ] **Step 2: Build the app**

Run: `just build`
Expected: Build succeeds.

- [ ] **Step 3: Run the app and verify menu item**

Run: `just run`
Verify: "View > Chat History" menu item exists with Cmd+Shift+H shortcut.

- [ ] **Step 4: Final commit**

```bash
jj describe -m "feat(history): complete chat history viewer v1"
```
