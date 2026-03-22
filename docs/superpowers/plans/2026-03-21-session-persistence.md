# Session Persistence Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Persist workspace pane layouts, tab identity, and Claude Code sessions across app restarts so the user picks up exactly where they left off.

**Architecture:** A `SessionStateManager` serializes per-workspace pane trees to a single JSON file at `~/Library/Application Support/Tempest/session-state.json` using atomic writes. On launch, saved state is matched to discovered workspaces by path and pane trees are rebuilt. Claude tabs resume via `claude --resume <sessionID>`, with session IDs looked up from `~/.claude/sessions/{PID}.json` at save time.

**Tech Stack:** Swift 6, SwiftUI, Foundation (`Data.write(to:options:.atomic)`), libghostty-spm (TerminalViewState)

**Spec:** `docs/superpowers/specs/2026-03-21-session-persistence-design.md`

**Note on libghostty PID prerequisite:** The spec lists adding `childProcessID` to libghostty-spm as a prerequisite. Since the Ghostty C API does not expose child PIDs and modifying it requires Zig compilation, this plan uses cwd-based session matching (Task 10) as the primary approach instead. The libghostty change is deferred to a future PR.

---

## File Structure

| File | Action | Responsibility |
|------|--------|----------------|
| `Tempest/Session/SessionStateManager.swift` | Create | Codable state models, save/load logic, auto-save timer, PID→session lookup |
| `Tempest/Models/PaneNode.swift` | Modify | Add `processID: pid_t?` to `PaneTab` |
| `Tempest/Session/SessionManager.swift` | Modify | Add `createResumeSessionByID` method using `claude --resume <sessionID>` |
| `Tempest/Config/AppConfig.swift` | Modify | Fix `data.write()` to use `.atomic` option |
| `Tempest/TempestApp.swift` | Modify | Wire `NSWindow.setFrameAutosaveName`, save-on-quit/sleep, load-on-launch |
| `Tempest/Views/WorkspaceDetailView.swift` | Modify | Accept restored pane state, expose state for saving, show resume-failed error UI |
| `Tempest/Workspace/WorkspaceManager.swift` | Modify | Store/restore `selectedWorkspacePath`, expose pane state registry |
| `TempestTests/Session/SessionStateManagerTests.swift` | Create | Encode/decode round-trips, PID lookup, edge cases |
| `TempestTests/Session/SessionManagerTests.swift` | Modify | Test new `buildResumeByIDCommandString` |
| `TempestTests/Models/PaneNodeTests.swift` | Modify | Test `processID` field on `PaneTab` |

---

### Task 0: Fix atomic writes in AppConfig

**Files:**
- Modify: `Tempest/Config/AppConfig.swift:41,60`

- [ ] **Step 0.1: Write failing test for atomic write option**

Add to `TempestTests/Config/AppConfigTests.swift`:

```swift
func testSaveUsesAtomicWrite() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let configURL = tempDir.appendingPathComponent("config.json")
    let config = AppConfig()
    try config.save(to: configURL)

    // Verify the file was written successfully
    let loaded = try AppConfig.load(from: configURL)
    XCTAssertEqual(config.workspaceRoot, loaded.workspaceRoot)
}
```

Note: We can't directly test that `.atomic` is used, but this verifies the write still works after the change.

- [ ] **Step 0.2: Run test to verify it passes (baseline)**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/AppConfigTests/testSaveUsesAtomicWrite 2>&1 | tail -20`

- [ ] **Step 0.3: Fix both write calls to use `.atomic`**

In `Tempest/Config/AppConfig.swift`, change line 41:
```swift
// Before:
try data.write(to: url)

// After:
try data.write(to: url, options: .atomic)
```

And change line 60 in `saveRepoPaths`:
```swift
// Before:
try data.write(to: url)

// After:
try data.write(to: url, options: .atomic)
```

- [ ] **Step 0.4: Run test to verify it still passes**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/AppConfigTests 2>&1 | tail -20`

- [ ] **Step 0.5: Commit**

```bash
jj describe -m "fix: use atomic writes in AppConfig to prevent corruption"
jj new
```

---

### Task 1: Add `processID` to `PaneTab`

**Files:**
- Modify: `Tempest/Models/PaneNode.swift:9-23`
- Modify: `TempestTests/Models/PaneNodeTests.swift`

- [ ] **Step 1.1: Write failing test for processID field**

Add to `TempestTests/Models/PaneNodeTests.swift`:

```swift
// MARK: - PaneTab processID

func testPaneTabDefaultProcessIDIsNil() {
    let tab = makeTab(kind: .shell, label: "zsh")
    XCTAssertNil(tab.processID)
}

func testPaneTabWithProcessID() {
    var tab = makeTab(kind: .claude, label: "Claude")
    tab.processID = 12345
    XCTAssertEqual(tab.processID, 12345)
}
```

- [ ] **Step 1.2: Run test to verify it fails**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/PaneNodeTests/testPaneTabDefaultProcessIDIsNil 2>&1 | tail -20`
Expected: Compilation error — `processID` does not exist on `PaneTab`

- [ ] **Step 1.3: Add processID field to PaneTab**

In `Tempest/Models/PaneNode.swift`, modify the `PaneTab` struct:

```swift
struct PaneTab: Identifiable {
    let id: UUID
    let terminalState: TerminalViewState?  // nil only in unit tests
    let kind: PaneTabKind
    let label: String
    var isAlive: Bool
    var processID: pid_t?

    init(id: UUID = UUID(), terminalState: TerminalViewState? = nil, kind: PaneTabKind, label: String, isAlive: Bool = true, processID: pid_t? = nil) {
        self.id = id
        self.terminalState = terminalState
        self.kind = kind
        self.label = label
        self.isAlive = isAlive
        self.processID = processID
    }
}
```

- [ ] **Step 1.4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/PaneNodeTests 2>&1 | tail -20`
Expected: All PaneNodeTests pass

- [ ] **Step 1.5: Commit**

```bash
jj describe -m "feat: add processID field to PaneTab for session persistence"
jj new
```

---

### Task 2: Add resume-by-session-ID to SessionManager

**Files:**
- Modify: `Tempest/Session/SessionManager.swift`
- Modify: `TempestTests/Session/SessionManagerTests.swift`

- [ ] **Step 2.1: Write failing test for resume-by-ID command string**

Add to `TempestTests/Session/SessionManagerTests.swift`:

```swift
func testBuildCommandResumeBySessionID() {
    var config = AppConfig()
    config.claudeArgs = ["--dangerously-skip-permissions"]
    let sm = SessionManager(config: config)
    let cmd = sm.buildCommandString(claudePath: "/usr/local/bin/claude", resumeSessionID: "abc-123")
    XCTAssertEqual(cmd, "/usr/local/bin/claude --resume abc-123 --dangerously-skip-permissions")
}

func testBuildCommandResumeBySessionIDNoArgs() {
    var config = AppConfig()
    config.claudeArgs = []
    let sm = SessionManager(config: config)
    let cmd = sm.buildCommandString(claudePath: "/usr/local/bin/claude", resumeSessionID: "abc-123")
    XCTAssertEqual(cmd, "/usr/local/bin/claude --resume abc-123")
}
```

- [ ] **Step 2.2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionManagerTests/testBuildCommandResumeBySessionID 2>&1 | tail -20`
Expected: Compilation error — no `resumeSessionID` parameter

- [ ] **Step 2.3: Add new overload and createResumeSessionByID**

**Important:** Keep the existing `buildCommandString(claudePath:resume:)` method unchanged. This is a NEW overload, not a replacement. The existing method and its tests remain as-is.

In `Tempest/Session/SessionManager.swift`, add these new methods (do not modify existing ones):

```swift
/// Create a TerminalViewState configured to resume a specific Claude Code session by ID.
func createResumeSessionByID(_ sessionID: String, in workspacePath: URL) throws -> TerminalViewState {
    let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
    let command = buildCommandString(claudePath: claudePath, resumeSessionID: sessionID)
    return makeTerminalState(command: command, workingDirectory: workspacePath.path)
}

nonisolated func buildCommandString(claudePath: String, resumeSessionID: String) -> String {
    var parts = [claudePath]
    parts.append("--resume")
    parts.append(resumeSessionID)
    parts.append(contentsOf: config.claudeArgs)
    return parts.joined(separator: " ")
}
```

- [ ] **Step 2.4: Run all SessionManager tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionManagerTests 2>&1 | tail -20`
Expected: All pass

- [ ] **Step 2.5: Commit**

```bash
jj describe -m "feat: add resume-by-session-ID to SessionManager"
jj new
```

---

### Task 3: Create SessionStateManager — Codable state models

**Files:**
- Create: `Tempest/Session/SessionStateManager.swift`
- Create: `TempestTests/Session/SessionStateManagerTests.swift`

- [ ] **Step 3.1: Write failing tests for Codable state models**

Create `TempestTests/Session/SessionStateManagerTests.swift`:

```swift
import XCTest
@testable import Tempest

@MainActor
final class SessionStateManagerTests: XCTestCase {

    // MARK: - Round-trip encoding

    func testEmptyStateRoundTrip() throws {
        let state = SessionState(version: 1, savedAt: Date(), selectedWorkspacePath: nil, workspaces: [:])
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(SessionState.self, from: data)
        XCTAssertEqual(decoded.version, 1)
        XCTAssertNil(decoded.selectedWorkspacePath)
        XCTAssertTrue(decoded.workspaces.isEmpty)
    }

    func testStateWithWorkspaceRoundTrip() throws {
        let tab1 = PaneTabState(kind: .claude, label: "Session 1", sessionID: "abc-123")
        let tab2 = PaneTabState(kind: .shell, label: "Shell", sessionID: nil)
        let leaf = PaneNodeState.leaf(PaneState(tabs: [tab1, tab2], selectedTabIndex: 0))
        let wps = WorkspacePaneState(workspacePath: "/Users/test/repo", paneTree: leaf)

        let state = SessionState(
            version: 1,
            savedAt: Date(),
            selectedWorkspacePath: "/Users/test/repo",
            workspaces: ["/Users/test/repo": wps]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        let data = try encoder.encode(state)
        let decoded = try JSONDecoder().decode(SessionState.self, from: data)

        XCTAssertEqual(decoded.selectedWorkspacePath, "/Users/test/repo")
        XCTAssertEqual(decoded.workspaces.count, 1)

        let decodedWps = decoded.workspaces["/Users/test/repo"]
        XCTAssertNotNil(decodedWps)

        if case .leaf(let pane) = decodedWps?.paneTree {
            XCTAssertEqual(pane.tabs.count, 2)
            XCTAssertEqual(pane.tabs[0].kind, .claude)
            XCTAssertEqual(pane.tabs[0].sessionID, "abc-123")
            XCTAssertEqual(pane.tabs[1].kind, .shell)
            XCTAssertNil(pane.tabs[1].sessionID)
            XCTAssertEqual(pane.selectedTabIndex, 0)
        } else {
            XCTFail("Expected leaf node")
        }
    }

    func testSplitNodeRoundTrip() throws {
        let leaf1 = PaneNodeState.leaf(PaneState(tabs: [], selectedTabIndex: 0))
        let leaf2 = PaneNodeState.leaf(PaneState(tabs: [], selectedTabIndex: 0))
        let split = PaneNodeState.split(children: [leaf1, leaf2], ratios: [0.4, 0.6])

        let wps = WorkspacePaneState(workspacePath: "/tmp", paneTree: split)
        let state = SessionState(version: 1, savedAt: Date(), selectedWorkspacePath: nil, workspaces: ["/tmp": wps])

        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(SessionState.self, from: data)

        let decodedWps = decoded.workspaces["/tmp"]!
        if case .split(let children, let ratios) = decodedWps.paneTree {
            XCTAssertEqual(children.count, 2)
            XCTAssertEqual(ratios[0], 0.4, accuracy: 0.001)
            XCTAssertEqual(ratios[1], 0.6, accuracy: 0.001)
        } else {
            XCTFail("Expected split node")
        }
    }
}
```

- [ ] **Step 3.2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests 2>&1 | tail -20`
Expected: Compilation error — types don't exist

- [ ] **Step 3.3: Implement Codable state models**

Create `Tempest/Session/SessionStateManager.swift`:

```swift
import Foundation

// MARK: - Codable State Models

struct SessionState: Codable {
    let version: Int
    let savedAt: Date
    let selectedWorkspacePath: String?
    var workspaces: [String: WorkspacePaneState]  // var: mutated during restore to mark consumed workspaces
}

struct WorkspacePaneState: Codable {
    let workspacePath: String
    let paneTree: PaneNodeState
}

enum PaneTabKindState: String, Codable {
    case claude
    case shell
}

struct PaneTabState: Codable {
    let kind: PaneTabKindState
    let label: String
    let sessionID: String?
}

struct PaneState: Codable {
    let tabs: [PaneTabState]
    let selectedTabIndex: Int
}

enum PaneNodeState: Codable {
    case leaf(PaneState)
    case split(children: [PaneNodeState], ratios: [CGFloat])

    private enum CodingKeys: String, CodingKey {
        case type
        case pane
        case children
        case ratios
    }

    private enum NodeType: String, Codable {
        case leaf
        case split
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .leaf(let pane):
            try container.encode(NodeType.leaf, forKey: .type)
            try container.encode(pane, forKey: .pane)
        case .split(let children, let ratios):
            try container.encode(NodeType.split, forKey: .type)
            try container.encode(children, forKey: .children)
            try container.encode(ratios, forKey: .ratios)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(NodeType.self, forKey: .type)
        switch type {
        case .leaf:
            let pane = try container.decode(PaneState.self, forKey: .pane)
            self = .leaf(pane)
        case .split:
            let children = try container.decode([PaneNodeState].self, forKey: .children)
            let ratios = try container.decode([CGFloat].self, forKey: .ratios)
            self = .split(children: children, ratios: ratios)
        }
    }
}
```

- [ ] **Step 3.4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests 2>&1 | tail -20`
Expected: All pass

- [ ] **Step 3.5: Commit**

```bash
jj describe -m "feat: add Codable state models for session persistence"
jj new
```

---

### Task 4: SessionStateManager — save/load logic

**Files:**
- Modify: `Tempest/Session/SessionStateManager.swift`
- Modify: `TempestTests/Session/SessionStateManagerTests.swift`

- [ ] **Step 4.1: Write failing tests for save and load**

Add to `TempestTests/Session/SessionStateManagerTests.swift`:

```swift
// MARK: - Save and Load

func testSaveAndLoad() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let manager = SessionStateManager(directory: tempDir)

    let tab = PaneTabState(kind: .claude, label: "Session", sessionID: "sess-1")
    let leaf = PaneNodeState.leaf(PaneState(tabs: [tab], selectedTabIndex: 0))
    let state = SessionState(
        version: 1,
        savedAt: Date(),
        selectedWorkspacePath: "/Users/test/repo",
        workspaces: ["/Users/test/repo": WorkspacePaneState(workspacePath: "/Users/test/repo", paneTree: leaf)]
    )

    try manager.save(state)
    let loaded = manager.load()

    XCTAssertNotNil(loaded)
    XCTAssertEqual(loaded?.selectedWorkspacePath, "/Users/test/repo")
    XCTAssertEqual(loaded?.workspaces.count, 1)
}

func testLoadMissingFileReturnsNil() {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    let manager = SessionStateManager(directory: tempDir)

    let loaded = manager.load()
    XCTAssertNil(loaded)
}

func testLoadCorruptFileReturnsNilAndRenames() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let stateURL = tempDir.appendingPathComponent("session-state.json")
    try "not valid json{{{".data(using: .utf8)!.write(to: stateURL)

    let manager = SessionStateManager(directory: tempDir)
    let loaded = manager.load()
    XCTAssertNil(loaded)

    // Verify corrupt file was renamed
    let contents = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
    XCTAssertTrue(contents.contains(where: { $0.contains(".corrupt") }))
    XCTAssertFalse(contents.contains("session-state.json"))
}
```

- [ ] **Step 4.2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests/testSaveAndLoad 2>&1 | tail -20`
Expected: Compilation error — `SessionStateManager` class doesn't exist

- [ ] **Step 4.3: Implement SessionStateManager save/load**

Add to `Tempest/Session/SessionStateManager.swift`:

```swift
// MARK: - SessionStateManager

@MainActor @Observable
final class SessionStateManager {
    private let directory: URL
    private let stateFileName = "session-state.json"

    private var stateFileURL: URL {
        directory.appendingPathComponent(stateFileName)
    }

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.directory = appSupport.appendingPathComponent("Tempest")
        }
    }

    func save(_ state: SessionState) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try data.write(to: stateFileURL, options: .atomic)
    }

    private static let currentVersion = 1

    func load() -> SessionState? {
        guard FileManager.default.fileExists(atPath: stateFileURL.path) else {
            return nil
        }
        do {
            let data = try Data(contentsOf: stateFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let state = try decoder.decode(SessionState.self, from: data)
            if state.version > Self.currentVersion {
                print("[SessionStateManager] Unknown state version \(state.version) (current: \(Self.currentVersion)). Ignoring saved state.")
                return nil
            }
            return state
        } catch {
            print("[SessionStateManager] Failed to load state: \(error). Renaming corrupt file.")
            renameCorruptFile()
            return nil
        }
    }

    private func renameCorruptFile() {
        let timestamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let corruptName = "session-state.\(timestamp).corrupt"
        let corruptURL = directory.appendingPathComponent(corruptName)
        try? FileManager.default.moveItem(at: stateFileURL, to: corruptURL)
    }
}
```

- [ ] **Step 4.4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests 2>&1 | tail -20`
Expected: All pass

- [ ] **Step 4.5: Commit**

```bash
jj describe -m "feat: add SessionStateManager save/load with atomic writes"
jj new
```

---

### Task 5: SessionStateManager — PID → session ID lookup

**Files:**
- Modify: `Tempest/Session/SessionStateManager.swift`
- Modify: `TempestTests/Session/SessionStateManagerTests.swift`

- [ ] **Step 5.1: Write failing tests for PID lookup**

Add to `TempestTests/Session/SessionStateManagerTests.swift`:

```swift
// MARK: - PID to Session ID Lookup

func testLookupSessionIDFromPIDFile() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    let sessionsDir = tempDir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // Write a mock PID file matching Claude's format
    let pidFile = sessionsDir.appendingPathComponent("12345.json")
    let pidData = """
    {"pid": 12345, "sessionId": "e7889cc3-b2bd-44d2-8104-ad34b1e5318b", "cwd": "/Users/test/repo", "startedAt": 1774147626527}
    """.data(using: .utf8)!
    try pidData.write(to: pidFile)

    let sessionID = SessionStateManager.lookupSessionID(forPID: 12345, claudeDir: tempDir)
    XCTAssertEqual(sessionID, "e7889cc3-b2bd-44d2-8104-ad34b1e5318b")
}

func testLookupSessionIDMissingPIDFile() {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    let sessionID = SessionStateManager.lookupSessionID(forPID: 99999, claudeDir: tempDir)
    XCTAssertNil(sessionID)
}

func testLookupSessionIDCorruptPIDFile() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    let sessionsDir = tempDir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let pidFile = sessionsDir.appendingPathComponent("12345.json")
    try "not json".data(using: .utf8)!.write(to: pidFile)

    let sessionID = SessionStateManager.lookupSessionID(forPID: 12345, claudeDir: tempDir)
    XCTAssertNil(sessionID)
}
```

- [ ] **Step 5.2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests/testLookupSessionIDFromPIDFile 2>&1 | tail -20`
Expected: Compilation error — `lookupSessionID` doesn't exist

- [ ] **Step 5.3: Implement PID lookup**

Add to `Tempest/Session/SessionStateManager.swift`:

```swift
// MARK: - PID → Session ID Lookup

extension SessionStateManager {
    /// Claude Code PID file structure
    private struct ClaudeSessionFile: Codable {
        let pid: Int
        let sessionId: String
        let cwd: String
        let startedAt: Int64
    }

    /// Look up the Claude Code session ID for a given process ID.
    /// Reads `~/.claude/sessions/{pid}.json`.
    nonisolated static func lookupSessionID(forPID pid: pid_t, claudeDir: URL? = nil) -> String? {
        let baseDir = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let pidFile = baseDir
            .appendingPathComponent("sessions")
            .appendingPathComponent("\(pid).json")

        guard let data = try? Data(contentsOf: pidFile) else { return nil }
        guard let session = try? JSONDecoder().decode(ClaudeSessionFile.self, from: data) else { return nil }
        return session.sessionId
    }
}
```

- [ ] **Step 5.4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests 2>&1 | tail -20`
Expected: All pass

- [ ] **Step 5.5: Commit**

```bash
jj describe -m "feat: add PID to session ID lookup for Claude Code"
jj new
```

---

### Task 6: Snapshot — convert in-memory PaneNode to PaneNodeState

**Files:**
- Modify: `Tempest/Session/SessionStateManager.swift`
- Modify: `TempestTests/Session/SessionStateManagerTests.swift`

- [ ] **Step 6.1: Write failing tests for snapshot conversion**

Add to `TempestTests/Session/SessionStateManagerTests.swift`:

```swift
// MARK: - Snapshot Conversion

func testSnapshotLeafNode() {
    let tab1 = PaneTab(terminalState: nil, kind: .claude, label: "Session 1", processID: nil)
    let tab2 = PaneTab(terminalState: nil, kind: .shell, label: "Shell")
    let pane = Pane(tabs: [tab1, tab2], selectedTabID: tab2.id)
    let node = PaneNode.leaf(pane)

    let snapshot = SessionStateManager.snapshot(node: node, workspacePath: "/tmp/test")

    if case .leaf(let paneState) = snapshot {
        XCTAssertEqual(paneState.tabs.count, 2)
        XCTAssertEqual(paneState.tabs[0].kind, .claude)
        XCTAssertEqual(paneState.tabs[0].label, "Session 1")
        XCTAssertEqual(paneState.tabs[1].kind, .shell)
        XCTAssertEqual(paneState.selectedTabIndex, 1)
    } else {
        XCTFail("Expected leaf")
    }
}

func testSnapshotSplitNode() {
    let pane1 = Pane(tabs: [PaneTab(terminalState: nil, kind: .shell, label: "Shell")])
    let pane2 = Pane(tabs: [PaneTab(terminalState: nil, kind: .claude, label: "Claude")])
    let node = PaneNode.split(
        id: UUID(),
        children: [.leaf(pane1), .leaf(pane2)],
        ratios: [0.3, 0.7]
    )

    let snapshot = SessionStateManager.snapshot(node: node, workspacePath: "/tmp")

    if case .split(let children, let ratios) = snapshot {
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(ratios[0], 0.3, accuracy: 0.001)
        XCTAssertEqual(ratios[1], 0.7, accuracy: 0.001)
    } else {
        XCTFail("Expected split")
    }
}

func testSnapshotSelectedTabIndex() {
    let tab1 = PaneTab(terminalState: nil, kind: .shell, label: "Shell 1")
    let tab2 = PaneTab(terminalState: nil, kind: .claude, label: "Claude")
    let tab3 = PaneTab(terminalState: nil, kind: .shell, label: "Shell 2")
    let pane = Pane(tabs: [tab1, tab2, tab3], selectedTabID: tab2.id)
    let node = PaneNode.leaf(pane)

    let snapshot = SessionStateManager.snapshot(node: node, workspacePath: "/tmp")

    if case .leaf(let paneState) = snapshot {
        XCTAssertEqual(paneState.selectedTabIndex, 1)
    } else {
        XCTFail("Expected leaf")
    }
}

func testSnapshotNoSelectionDefaultsToZero() {
    let tab = PaneTab(terminalState: nil, kind: .shell, label: "Shell")
    let pane = Pane(tabs: [tab], selectedTabID: nil)
    let node = PaneNode.leaf(pane)

    let snapshot = SessionStateManager.snapshot(node: node, workspacePath: "/tmp")

    if case .leaf(let paneState) = snapshot {
        XCTAssertEqual(paneState.selectedTabIndex, 0)
    } else {
        XCTFail("Expected leaf")
    }
}
```

- [ ] **Step 6.2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests/testSnapshotLeafNode 2>&1 | tail -20`
Expected: Compilation error — `snapshot` method doesn't exist

- [ ] **Step 6.3: Implement snapshot conversion**

Add to `Tempest/Session/SessionStateManager.swift`:

```swift
// MARK: - Snapshot: PaneNode → PaneNodeState

extension SessionStateManager {
    /// Convert an in-memory PaneNode tree into a serializable PaneNodeState.
    /// Looks up Claude session IDs from PID files at snapshot time.
    /// Must run on MainActor because PaneNode contains TerminalViewState (not Sendable).
    static func snapshot(node: PaneNode, workspacePath: String, claudeDir: URL? = nil) -> PaneNodeState {
        switch node {
        case .leaf(let pane):
            let tabStates = pane.tabs.map { tab -> PaneTabState in
                let kind: PaneTabKindState = tab.kind == .claude ? .claude : .shell
                var sessionID: String? = nil
                if tab.kind == .claude, let pid = tab.processID, tab.isAlive {
                    sessionID = lookupSessionID(forPID: pid, claudeDir: claudeDir)
                }
                return PaneTabState(kind: kind, label: tab.label, sessionID: sessionID)
            }
            let selectedIndex: Int
            if let selectedID = pane.selectedTabID,
               let idx = pane.tabs.firstIndex(where: { $0.id == selectedID }) {
                selectedIndex = idx
            } else {
                selectedIndex = 0
            }
            return .leaf(PaneState(tabs: tabStates, selectedTabIndex: selectedIndex))

        case .split(_, let children, let ratios):
            let childStates = children.map { snapshot(node: $0, workspacePath: workspacePath, claudeDir: claudeDir) }
            return .split(children: childStates, ratios: ratios)
        }
    }
}
```

- [ ] **Step 6.4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests 2>&1 | tail -20`
Expected: All pass

- [ ] **Step 6.5: Commit**

```bash
jj describe -m "feat: add PaneNode to PaneNodeState snapshot conversion"
jj new
```

---

### Task 7: Auto-save timer and save-on-quit/sleep

**Files:**
- Modify: `Tempest/Session/SessionStateManager.swift`
- Modify: `Tempest/TempestApp.swift`

- [ ] **Step 7.1: Add auto-save timer to SessionStateManager**

Add to `SessionStateManager`:

```swift
private var autoSaveTimer: Timer?

/// Callback that provides the current state to save.
/// Set by the app to snapshot all workspace pane trees.
var stateProvider: (() -> SessionState?)?

func startAutoSave(interval: TimeInterval = 30) {
    stopAutoSave()
    autoSaveTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
        Task { @MainActor in
            self?.saveCurrentState()
        }
    }
}

func stopAutoSave() {
    autoSaveTimer?.invalidate()
    autoSaveTimer = nil
}

func saveCurrentState() {
    guard let state = stateProvider?() else { return }
    do {
        try save(state)
    } catch {
        print("[SessionStateManager] Auto-save failed: \(error)")
    }
}
```

- [ ] **Step 7.2: Wire up TempestApp for save-on-quit and save-on-sleep**

In `Tempest/TempestApp.swift`, add to `AppDelegate`:

```swift
var sessionStateManager: SessionStateManager?

func applicationWillTerminate(_ notification: Notification) {
    sessionStateManager?.saveCurrentState()
}
```

In `TempestApp`, add the state manager and sleep observer:

```swift
@State private var sessionStateManager = SessionStateManager()
```

In the `.task` modifier, after existing setup:

```swift
sessionStateManager.startAutoSave()

// Save on system sleep
NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.willSleepNotification,
    object: nil,
    queue: .main
) { _ in
    sessionStateManager.saveCurrentState()
}
```

Pass `sessionStateManager` to `ContentView` and down to `WorkspaceDetailView`.

- [ ] **Step 7.3: Add `NSWindow.setFrameAutosaveName` in AppDelegate**

In `AppDelegate.applicationDidFinishLaunching`:

```swift
for window in NSApp.windows {
    window.autorecalculatesKeyViewLoop = false
    window.setFrameAutosaveName("TempestMainWindow")
    // ...existing code...
}
```

- [ ] **Step 7.4: Wire AppDelegate to SessionStateManager**

In `TempestApp`, connect them:

```swift
.onAppear {
    appDelegate.sessionStateManager = sessionStateManager
}
```

- [ ] **Step 7.5: Run existing tests to verify nothing is broken**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All existing tests pass

- [ ] **Step 7.6: Commit**

```bash
jj describe -m "feat: add auto-save timer and save-on-quit/sleep for session state"
jj new
```

---

### Task 8: Expose pane state for saving from WorkspaceDetailView

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift`
- Modify: `Tempest/Workspace/WorkspaceManager.swift`

This is the key integration task. The challenge is that `WorkspaceDetailView` owns `rootNode` as `@State`, but we need to save it from the `SessionStateManager`. The approach: store pane trees in a registry on `WorkspaceManager` keyed by workspace path, so the state manager can access all workspaces' pane trees at save time.

- [ ] **Step 8.1: Add pane state registry to WorkspaceManager**

In `Tempest/Workspace/WorkspaceManager.swift`, add:

```swift
/// Per-workspace pane tree, keyed by workspace path string.
/// Updated by WorkspaceDetailView when pane structure changes.
var paneStates: [String: PaneNode] = [:]

/// Per-workspace focused pane ID, for restoring focus.
var paneFocusStates: [String: UUID] = [:]
```

- [ ] **Step 8.2: Update WorkspaceDetailView to sync pane state to manager**

In `WorkspaceDetailView`, add a method and call it whenever `rootNode` changes:

```swift
private func syncPaneStateToManager() {
    let key = workspace.path.path
    manager.paneStates[key] = rootNode
    if let focusedID = focusedPaneID {
        manager.paneFocusStates[key] = focusedID
    }
}
```

Call `syncPaneStateToManager()` after every mutation to `rootNode` (in `addTabToFocusedPane`, `closeTab`, `splitFocusedPane`, `handleDividerDrag`, `resetRatios`, `resizeFocused`, `addShellTabToPane`, `addClaudeTab`, `addShellTab`).

Use `.onChange(of: rootNode)` if `PaneNode` conforms to `Equatable` is impractical — instead, call `syncPaneStateToManager()` at the end of each mutating method.

- [ ] **Step 8.3: Wire stateProvider in SessionStateManager**

In `TempestApp`'s `.task` modifier, wire the state provider:

```swift
sessionStateManager.stateProvider = { [manager, sessionStateManager] in
    var workspaceStates: [String: WorkspacePaneState] = [:]
    for (path, node) in manager.paneStates {
        let snapshot = SessionStateManager.snapshot(node: node, workspacePath: path)
        workspaceStates[path] = WorkspacePaneState(workspacePath: path, paneTree: snapshot)
    }
    let selectedPath = manager.selectedWorkspace?.path.path
    return SessionState(
        version: 1,
        savedAt: Date(),
        selectedWorkspacePath: selectedPath,
        workspaces: workspaceStates
    )
}
```

- [ ] **Step 8.4: Run existing tests to verify nothing is broken**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All existing tests pass

- [ ] **Step 8.5: Commit**

```bash
jj describe -m "feat: expose pane state from views for session persistence saving"
jj new
```

---

### Task 9: Restore pane state on launch

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift`
- Modify: `Tempest/TempestApp.swift`
- Modify: `Tempest/Workspace/WorkspaceManager.swift`

- [ ] **Step 9.1: Add restore method to WorkspaceManager**

In `WorkspaceManager`:

```swift
/// Saved state loaded at startup, consumed by WorkspaceDetailViews on appear.
var savedSessionState: SessionState?

/// Load and apply saved session state.
func loadSessionState(from stateManager: SessionStateManager) {
    savedSessionState = stateManager.load()
    if let savedPath = savedSessionState?.selectedWorkspacePath {
        // Find the workspace with matching path and select it
        if let ws = workspaces.first(where: { $0.path.path == savedPath }) {
            selectedWorkspaceID = ws.id
        }
    }
}
```

- [ ] **Step 9.2: Call loadSessionState after workspaces are loaded**

In `TempestApp`'s `.task` modifier, after `await manager.loadRepos()`:

```swift
manager.loadSessionState(from: sessionStateManager)
```

- [ ] **Step 9.3: Restore pane tree in WorkspaceDetailView.onAppear**

In `WorkspaceDetailView`, modify the `.onAppear`:

```swift
.onAppear {
    sessionManager = SessionManager(config: manager.config)
    restoreSavedState()
}
```

Add the restore method:

```swift
private func restoreSavedState() {
    let pathKey = workspace.path.path
    guard let savedState = manager.savedSessionState,
          let workspaceState = savedState.workspaces[pathKey] else { return }

    // Consume this workspace's saved state so it's not restored again
    manager.savedSessionState?.workspaces.removeValue(forKey: pathKey)

    guard let sm = sessionManager else { return }

    rootNode = restoreNode(workspaceState.paneTree, sessionManager: sm)
    focusedPaneID = rootNode?.allPanes.first?.id
}

private func restoreNode(_ state: PaneNodeState, sessionManager sm: SessionManager) -> PaneNode? {
    switch state {
    case .leaf(let paneState):
        var tabs: [PaneTab] = []
        for tabState in paneState.tabs {
            let tab = restoreTab(tabState, sessionManager: sm)
            if let tab { tabs.append(tab) }
        }
        guard !tabs.isEmpty else { return nil }
        let selectedID: UUID?
        if paneState.selectedTabIndex >= 0, paneState.selectedTabIndex < tabs.count {
            selectedID = tabs[paneState.selectedTabIndex].id
        } else {
            selectedID = tabs.first?.id
        }
        return .leaf(Pane(tabs: tabs, selectedTabID: selectedID))

    case .split(let children, let ratios):
        let restoredChildren = children.compactMap { restoreNode($0, sessionManager: sm) }
        guard !restoredChildren.isEmpty else { return nil }
        if restoredChildren.count == 1 { return restoredChildren[0] }
        // Rebalance ratios if some children were removed
        let adjustedRatios: [CGFloat]
        if restoredChildren.count == children.count {
            adjustedRatios = ratios
        } else {
            let r = 1.0 / CGFloat(restoredChildren.count)
            adjustedRatios = Array(repeating: r, count: restoredChildren.count)
        }
        return .split(id: UUID(), children: restoredChildren, ratios: adjustedRatios)
    }
}

private func restoreTab(_ state: PaneTabState, sessionManager sm: SessionManager) -> PaneTab? {
    switch state.kind {
    case .claude:
        return restoreClaudeTab(state, sessionManager: sm)
    case .shell:
        return restoreShellTab(state, sessionManager: sm)
    }
}

private func restoreClaudeTab(_ state: PaneTabState, sessionManager sm: SessionManager) -> PaneTab? {
    do {
        let termState: TerminalViewState
        if let sessionID = state.sessionID {
            termState = try sm.createResumeSessionByID(sessionID, in: workspace.path)
        } else {
            termState = try sm.createResumeSession(in: workspace.path)
        }
        claudeCounter += 1
        let label = state.label
        let tab = PaneTab(terminalState: termState, kind: .claude, label: label)
        termState.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }
        return tab
    } catch {
        // Resume failed — create a placeholder dead tab
        claudeCounter += 1
        return PaneTab(terminalState: nil, kind: .claude, label: "\(state.label) (failed to resume)", isAlive: false)
    }
}

private func restoreShellTab(_ state: PaneTabState, sessionManager sm: SessionManager) -> PaneTab? {
    shellCounter += 1
    let termState = sm.createShellSession(in: workspace.path)
    let tab = PaneTab(terminalState: termState, kind: .shell, label: state.label)
    termState.onClose = { [tabID = tab.id] _ in
        markTabExited(tabID)
    }
    return tab
}
```

- [ ] **Step 9.4: Run existing tests to verify nothing is broken**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All tests pass

- [ ] **Step 9.5: Manual smoke test**

1. Launch Tempest, create a workspace, open a Claude session and a shell tab, split panes
2. Quit Tempest
3. Check `~/Library/Application Support/Tempest/session-state.json` exists and contains valid JSON
4. Relaunch Tempest — verify pane layout is restored, shell tab starts fresh, Claude session attempts to resume

- [ ] **Step 9.6: Commit**

```bash
jj describe -m "feat: restore pane state from saved session on launch"
jj new
```

---

### Task 10: PID population from child processes

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift`

Since libghostty doesn't expose child PIDs, we need to populate `PaneTab.processID` by finding child processes of Tempest. The approach: after launching a Claude session, use `sysctl` to find child PIDs of the Tempest process and match them by creation timing.

Alternative simpler approach: scan `~/.claude/sessions/` for all active PID files and match by `cwd` to workspace path. This is the fallback described in the spec.

- [ ] **Step 10.1: Implement cwd-based session matching**

Add to `SessionStateManager`:

```swift
/// Scan all active Claude session PID files and return session IDs matching the given cwd.
nonisolated static func findSessionIDs(forWorkspacePath path: String, claudeDir: URL? = nil) -> [String] {
    let baseDir = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    let sessionsDir = baseDir.appendingPathComponent("sessions")

    guard let files = try? FileManager.default.contentsOfDirectory(atPath: sessionsDir.path) else {
        return []
    }

    var results: [String] = []
    for file in files where file.hasSuffix(".json") {
        let fileURL = sessionsDir.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: fileURL),
              let session = try? JSONDecoder().decode(ClaudeSessionFile.self, from: data) else {
            continue
        }
        if session.cwd == path {
            results.append(session.sessionId)
        }
    }
    return results
}
```

- [ ] **Step 10.2: Use cwd-based matching in snapshot when processID is nil**

Update the `snapshot` method's Claude tab handling to fall back to cwd matching when `processID` is nil:

```swift
// In snapshot(), for Claude tabs without a processID:
if tab.kind == .claude, tab.isAlive {
    if let pid = tab.processID {
        sessionID = lookupSessionID(forPID: pid, claudeDir: claudeDir)
    }
    // Fallback: if no PID, try cwd-based matching (returns first match)
    if sessionID == nil {
        let matches = findSessionIDs(forWorkspacePath: workspacePath, claudeDir: claudeDir)
        sessionID = matches.first
    }
}
```

- [ ] **Step 10.3: Write test for cwd-based matching**

Add to `SessionStateManagerTests`:

```swift
func testFindSessionIDsByWorkspacePath() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    let sessionsDir = tempDir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // Two sessions in same directory
    let pid1Data = """
    {"pid": 111, "sessionId": "session-aaa", "cwd": "/Users/test/repo", "startedAt": 100}
    """.data(using: .utf8)!
    try pid1Data.write(to: sessionsDir.appendingPathComponent("111.json"))

    let pid2Data = """
    {"pid": 222, "sessionId": "session-bbb", "cwd": "/Users/test/repo", "startedAt": 200}
    """.data(using: .utf8)!
    try pid2Data.write(to: sessionsDir.appendingPathComponent("222.json"))

    // Different directory
    let pid3Data = """
    {"pid": 333, "sessionId": "session-ccc", "cwd": "/Users/test/other", "startedAt": 300}
    """.data(using: .utf8)!
    try pid3Data.write(to: sessionsDir.appendingPathComponent("333.json"))

    let results = SessionStateManager.findSessionIDs(forWorkspacePath: "/Users/test/repo", claudeDir: tempDir)
    XCTAssertEqual(results.count, 2)
    XCTAssertTrue(results.contains("session-aaa"))
    XCTAssertTrue(results.contains("session-bbb"))
}
```

- [ ] **Step 10.4: Run tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionStateManagerTests 2>&1 | tail -20`
Expected: All pass

- [ ] **Step 10.5: Commit**

```bash
jj describe -m "feat: add cwd-based Claude session matching as PID fallback"
jj new
```

---

### Task 11: Resume-failed error UI

**Files:**
- Modify: `Tempest/Views/PaneView.swift`

- [ ] **Step 11.1: Read PaneView.swift to understand current tab rendering**

Read `Tempest/Views/PaneView.swift` to understand how tabs are rendered and where to add the error state.

- [ ] **Step 11.2: Add error state for failed-resume tabs**

Add `onStartNewSession` callback to `PaneView`'s parameters:

```swift
struct PaneView: View {
    let pane: Pane
    let isFocused: Bool
    let isMaximized: Bool
    let onSelectTab: (UUID) -> Void
    let onCloseTab: (UUID) -> Void
    let onAddShell: () -> Void
    let onFocus: () -> Void
    let onStartNewSession: (() -> Void)?  // NEW
```

Replace the existing conditional rendering in `PaneView.body` (currently at lines 58-69) with this full chain:

```swift
if let tab = pane.selectedTab {
    if let state = tab.terminalState {
        TerminalFocusWrapper(terminalState: state, shouldFocus: isFocused)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(tab.id)
    } else if !tab.isAlive {
        // Resume failed placeholder
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Session could not be resumed")
                .font(.headline)
            Button("Start New Session") {
                onStartNewSession?()
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
        ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
} else {
    ContentUnavailableView(
        "No Tabs",
        systemImage: "terminal",
        description: Text("This pane has no tabs.")
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
}
```

- [ ] **Step 11.3: Wire onStartNewSession through PaneTreeView and WorkspaceDetailView**

In `PaneTreeView`, add `onStartNewSession: (UUID) -> Void` parameter and pass it through to `PaneView`:

```swift
PaneView(
    pane: pane,
    isFocused: ...,
    isMaximized: ...,
    onSelectTab: ...,
    onCloseTab: ...,
    onAddShell: ...,
    onFocus: ...,
    onStartNewSession: { onStartNewSession(pane.id) }
)
```

In `WorkspaceDetailView`, add the handler when creating `PaneTreeView`:

```swift
onStartNewSession: { paneID in
    replaceDeadTabWithNewSession(inPane: paneID)
}
```

Add the method to `WorkspaceDetailView`:

```swift
private func replaceDeadTabWithNewSession(inPane paneID: UUID) {
    guard let sm = sessionManager, let node = rootNode,
          let pane = node.findPane(id: paneID) else { return }

    // Find the dead tab
    guard let deadTab = pane.tabs.first(where: { !$0.isAlive && $0.terminalState == nil }) else { return }

    // Remove dead tab and add a new Claude session
    rootNode = rootNode?.updatingPane(id: paneID) { p in
        p.tabs.removeAll { $0.id == deadTab.id }
    }
    addClaudeTab(resume: false)
}
```

- [ ] **Step 11.4: Run existing tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All pass

- [ ] **Step 11.5: Commit**

```bash
jj describe -m "feat: add resume-failed error UI with Start New Session button"
jj new
```

---

### Task 12: End-to-end integration test

**Files:**
- Modify: `TempestTests/Session/SessionStateManagerTests.swift`

- [ ] **Step 12.1: Write E2E round-trip test**

```swift
func testFullSaveRestoreRoundTrip() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let manager = SessionStateManager(directory: tempDir)

    // Build a realistic state: split with 2 panes, mixed tabs
    let claudeTab = PaneTabState(kind: .claude, label: "Session 1", sessionID: "abc-123")
    let shellTab = PaneTabState(kind: .shell, label: "Shell", sessionID: nil)
    let leaf1 = PaneNodeState.leaf(PaneState(tabs: [claudeTab, shellTab], selectedTabIndex: 0))

    let claude2Tab = PaneTabState(kind: .claude, label: "Session 2", sessionID: "def-456")
    let leaf2 = PaneNodeState.leaf(PaneState(tabs: [claude2Tab], selectedTabIndex: 0))

    let split = PaneNodeState.split(children: [leaf1, leaf2], ratios: [0.6, 0.4])
    let wps = WorkspacePaneState(workspacePath: "/Users/test/repo", paneTree: split)

    let state = SessionState(
        version: 1,
        savedAt: Date(),
        selectedWorkspacePath: "/Users/test/repo",
        workspaces: ["/Users/test/repo": wps]
    )

    // Save
    try manager.save(state)

    // Verify file exists
    let fileURL = tempDir.appendingPathComponent("session-state.json")
    XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

    // Load
    let loaded = manager.load()
    XCTAssertNotNil(loaded)
    XCTAssertEqual(loaded?.version, 1)
    XCTAssertEqual(loaded?.selectedWorkspacePath, "/Users/test/repo")

    let loadedWps = loaded?.workspaces["/Users/test/repo"]
    XCTAssertNotNil(loadedWps)

    // Verify split structure
    if case .split(let children, let ratios) = loadedWps?.paneTree {
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(ratios[0], 0.6, accuracy: 0.001)
        XCTAssertEqual(ratios[1], 0.4, accuracy: 0.001)

        // First pane: 2 tabs
        if case .leaf(let pane1) = children[0] {
            XCTAssertEqual(pane1.tabs.count, 2)
            XCTAssertEqual(pane1.tabs[0].sessionID, "abc-123")
            XCTAssertEqual(pane1.tabs[1].kind, .shell)
        } else {
            XCTFail("Expected leaf for first child")
        }

        // Second pane: 1 tab
        if case .leaf(let pane2) = children[1] {
            XCTAssertEqual(pane2.tabs.count, 1)
            XCTAssertEqual(pane2.tabs[0].sessionID, "def-456")
        } else {
            XCTFail("Expected leaf for second child")
        }
    } else {
        XCTFail("Expected split node")
    }
}

func testMultipleWorkspacesPersistence() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let manager = SessionStateManager(directory: tempDir)

    let ws1 = WorkspacePaneState(
        workspacePath: "/repo1",
        paneTree: .leaf(PaneState(tabs: [PaneTabState(kind: .claude, label: "S1", sessionID: "s1")], selectedTabIndex: 0))
    )
    let ws2 = WorkspacePaneState(
        workspacePath: "/repo2",
        paneTree: .leaf(PaneState(tabs: [PaneTabState(kind: .shell, label: "Shell", sessionID: nil)], selectedTabIndex: 0))
    )

    let state = SessionState(
        version: 1,
        savedAt: Date(),
        selectedWorkspacePath: "/repo1",
        workspaces: ["/repo1": ws1, "/repo2": ws2]
    )

    try manager.save(state)
    let loaded = manager.load()

    XCTAssertEqual(loaded?.workspaces.count, 2)
    XCTAssertNotNil(loaded?.workspaces["/repo1"])
    XCTAssertNotNil(loaded?.workspaces["/repo2"])
}
```

- [ ] **Step 12.2: Run all tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All tests pass

- [ ] **Step 12.3: Commit**

```bash
jj describe -m "test: add E2E round-trip tests for session persistence"
jj new
```

---

### Task 13: Manual validation and cleanup

- [ ] **Step 13.1: Full manual smoke test**

1. Build and launch Tempest fresh (delete `~/Library/Application Support/Tempest/session-state.json` if it exists)
2. Open a repository, create/select a workspace
3. Start a Claude session, open a shell tab, split panes
4. Wait 30+ seconds (auto-save fires)
5. Quit Tempest
6. Verify `session-state.json` exists and has correct structure
7. Relaunch Tempest
8. Verify: pane layout restored, shell tab is fresh, Claude session attempts resume
9. Verify: window position/size is restored

- [ ] **Step 13.2: Test error cases**

1. Corrupt the state file manually → verify app launches with empty state and file is renamed to `.corrupt`
2. Delete a workspace directory while Tempest is closed → verify orphaned state is silently discarded
3. Kill Tempest with `kill -9` → verify state from last auto-save is used on next launch

- [ ] **Step 13.3: Run full test suite one final time**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All tests pass

- [ ] **Step 13.4: Commit any cleanup**

```bash
jj describe -m "chore: session persistence cleanup and final validation"
jj new
```
