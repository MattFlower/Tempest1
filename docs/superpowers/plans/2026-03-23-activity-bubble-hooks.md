# Activity Bubble Hooks Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace Tempest's binary alive/dead activity bubble with rich session status (working/needsInput/idle) using Claude Code hooks injected via `--settings`.

**Architecture:** A bundled Swift CLI binary (`tempest-hook`) receives hook events from Claude Code, enriches them with PID and event type, and sends JSON to Tempest over a Unix domain socket. `HookEventListener` accepts socket connections, `SessionActivityTracker` maps PIDs to activity states, and the existing UI components read the new state.

**Tech Stack:** Swift 6.0, macOS 14.0+, GCD/DispatchSource for async socket I/O, XcodeGen for project config.

---

## File Structure

### New Files

| File | Responsibility |
|------|---------------|
| `TempestHook/main.swift` | CLI binary entry point — reads stdin JSON, injects event_type + PID, sends to socket |
| `Tempest/Hooks/HookEvent.swift` | `HookEvent` Codable struct and `ActivityState` enum |
| `Tempest/Hooks/HookEventListener.swift` | Unix domain socket server — accept, parse, dispatch |
| `Tempest/Hooks/SessionActivityTracker.swift` | PID → ActivityState map, stale PID cleanup timer |
| `Tempest/Hooks/HookSettingsBuilder.swift` | Generate per-session `--settings` JSON temp files |
| `TempestTests/Hooks/HookEventTests.swift` | Tests for HookEvent parsing and ActivityState ordering |
| `TempestTests/Hooks/SessionActivityTrackerTests.swift` | Tests for state machine transitions and aggregation |
| `TempestTests/Hooks/HookSettingsBuilderTests.swift` | Tests for JSON output correctness |
| `TempestTests/Hooks/HookEventListenerTests.swift` | Tests for socket lifecycle |

### Modified Files

| File | Change |
|------|--------|
| `project.yml` | Add `TempestHook` CLI target, add it as dependency of `Tempest` |
| `Tempest/Models/WorkspaceStatus.swift` | Add `.working` and `.needsInput` cases |
| `Tempest/Models/PaneNode.swift:9-25` | Add `activityState: ActivityState?` to `PaneTab` |
| `Tempest/Models/PaneNode.swift:207-230` | Update `derivedWorkspaceStatus` to use activity states |
| `Tempest/Session/SessionManager.swift:50-67` | Add `--settings` to command building |
| `Tempest/Views/SidebarView.swift:104-122` | Update `StatusDot` color mapping |
| `Tempest/Views/PaneView.swift:133-167` | Update tab indicator colors |
| `Tempest/Views/WorkspaceDetailView.swift:589-620` | Update `StatusBadge` labels and colors |
| `Tempest/TempestApp.swift` | Start/stop `HookEventListener` on app lifecycle |
| `Tempest/Views/WorkspaceDetailView.swift:130-152` | Wire `SessionActivityTracker` to tab creation |
| `TempestTests/Models/PaneNodeTests.swift` | Add tests for new derived status with activity states |
| `TempestTests/Session/SessionManagerTests.swift` | Add tests for `--settings` in command strings |

---

### Task 1: HookEvent model and ActivityState enum

**Files:**
- Create: `Tempest/Hooks/HookEvent.swift`
- Create: `TempestTests/Hooks/HookEventTests.swift`

- [ ] **Step 1: Write failing tests for ActivityState ordering**

In `TempestTests/Hooks/HookEventTests.swift`:

```swift
import XCTest
@testable import Tempest

final class HookEventTests: XCTestCase {

    // MARK: - ActivityState Comparable

    func testNeedsInputIsHighestPriority() {
        let states: [ActivityState] = [.idle, .working, .needsInput]
        XCTAssertEqual(states.min(), .needsInput)
    }

    func testWorkingBeatsIdle() {
        let states: [ActivityState] = [.idle, .working]
        XCTAssertEqual(states.min(), .working)
    }

    func testSingleStateReturnsItself() {
        XCTAssertEqual([ActivityState.idle].min(), .idle)
    }

    func testEmptyArrayReturnsNil() {
        let states: [ActivityState] = []
        XCTAssertNil(states.min())
    }

    // MARK: - HookEvent Parsing

    func testParseValidEvent() throws {
        let json = """
        {"event_type":"pre_tool_use","pid":42301,"session_id":"abc-123"}
        """
        let event = try JSONDecoder().decode(HookEvent.self, from: Data(json.utf8))
        XCTAssertEqual(event.eventType, "pre_tool_use")
        XCTAssertEqual(event.pid, 42301)
        XCTAssertEqual(event.sessionID, "abc-123")
    }

    func testParseEventWithoutOptionalFields() throws {
        let json = """
        {"event_type":"session_start","pid":100}
        """
        let event = try JSONDecoder().decode(HookEvent.self, from: Data(json.utf8))
        XCTAssertEqual(event.eventType, "session_start")
        XCTAssertNil(event.sessionID)
        XCTAssertNil(event.cwd)
    }

    func testParseEventMissingRequiredFieldThrows() {
        let json = """
        {"event_type":"stop"}
        """
        XCTAssertThrowsError(try JSONDecoder().decode(HookEvent.self, from: Data(json.utf8)))
    }

    // MARK: - ActivityState from event type

    func testActivityStateFromEventType() {
        XCTAssertEqual(ActivityState.from(eventType: "session_start"), .working)
        XCTAssertEqual(ActivityState.from(eventType: "user_prompt"), .working)
        XCTAssertEqual(ActivityState.from(eventType: "pre_tool_use"), .working)
        XCTAssertEqual(ActivityState.from(eventType: "stop"), .idle)
        XCTAssertEqual(ActivityState.from(eventType: "idle_prompt"), .idle)
        XCTAssertEqual(ActivityState.from(eventType: "permission_request"), .needsInput)
        XCTAssertEqual(ActivityState.from(eventType: "permission_prompt"), .needsInput)
    }

    func testActivityStateFromUnknownEventDefaultsToWorking() {
        XCTAssertEqual(ActivityState.from(eventType: "unknown_event"), .working)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/HookEventTests 2>&1 | tail -20`
Expected: Compilation errors — `HookEvent` and `ActivityState` not defined.

- [ ] **Step 3: Implement HookEvent and ActivityState**

Create `Tempest/Hooks/HookEvent.swift`:

```swift
import Foundation

/// Activity state of a Claude Code session, ordered by urgency (most urgent = lowest raw value).
/// Conforms to Comparable so workspace-level aggregation is simply `states.min()`.
enum ActivityState: Int, Comparable, Sendable {
    case needsInput = 0
    case working = 1
    case idle = 2

    static func < (lhs: ActivityState, rhs: ActivityState) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    static func from(eventType: String) -> ActivityState {
        switch eventType {
        case "session_start", "user_prompt", "pre_tool_use":
            return .working
        case "permission_request", "permission_prompt":
            return .needsInput
        case "stop", "idle_prompt":
            return .idle
        default:
            return .working
        }
    }
}

/// A hook event received from the tempest-hook CLI binary over the Unix socket.
struct HookEvent: Codable, Sendable {
    let eventType: String
    let pid: pid_t
    let sessionID: String?
    let cwd: String?
    let transcriptPath: String?
    let toolName: String?

    enum CodingKeys: String, CodingKey {
        case eventType = "event_type"
        case pid
        case sessionID = "session_id"
        case cwd
        case transcriptPath = "transcript_path"
        case toolName = "tool_name"
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/HookEventTests 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat: add HookEvent model and ActivityState enum"
jj new
```

---

### Task 2: SessionActivityTracker

**Files:**
- Create: `Tempest/Hooks/SessionActivityTracker.swift`
- Create: `TempestTests/Hooks/SessionActivityTrackerTests.swift`

- [ ] **Step 1: Write failing tests for state transitions**

In `TempestTests/Hooks/SessionActivityTrackerTests.swift`:

```swift
import XCTest
@testable import Tempest

@MainActor
final class SessionActivityTrackerTests: XCTestCase {

    func testSessionStartSetsWorking() {
        let tracker = SessionActivityTracker()
        let event = makeEvent(type: "session_start", pid: 100)
        tracker.handleEvent(event)
        XCTAssertEqual(tracker.activityState(for: 100), .working)
    }

    func testStopSetsIdle() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "stop", pid: 100))
        XCTAssertEqual(tracker.activityState(for: 100), .idle)
    }

    func testPermissionRequestSetsNeedsInput() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "permission_request", pid: 100))
        XCTAssertEqual(tracker.activityState(for: 100), .needsInput)
    }

    func testUserPromptTransitionsFromNeedsInputToWorking() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "permission_request", pid: 100))
        tracker.handleEvent(makeEvent(type: "user_prompt", pid: 100))
        XCTAssertEqual(tracker.activityState(for: 100), .working)
    }

    func testSessionEndRemovesSession() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "session_end", pid: 100))
        XCTAssertNil(tracker.activityState(for: 100))
    }

    func testMultipleSessionsTrackedIndependently() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "session_start", pid: 200))
        tracker.handleEvent(makeEvent(type: "stop", pid: 100))
        XCTAssertEqual(tracker.activityState(for: 100), .idle)
        XCTAssertEqual(tracker.activityState(for: 200), .working)
    }

    func testUnknownPIDReturnsNil() {
        let tracker = SessionActivityTracker()
        XCTAssertNil(tracker.activityState(for: 999))
    }

    func testRemoveSessionByPID() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.removeSession(pid: 100)
        XCTAssertNil(tracker.activityState(for: 100))
    }

    // MARK: - Aggregation

    func testAggregateStateNeedsInputWins() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "session_start", pid: 200))
        tracker.handleEvent(makeEvent(type: "permission_request", pid: 200))
        XCTAssertEqual(tracker.aggregateState(for: [100, 200]), .needsInput)
    }

    func testAggregateStateWorkingBeatsIdle() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        tracker.handleEvent(makeEvent(type: "stop", pid: 100))
        tracker.handleEvent(makeEvent(type: "session_start", pid: 200))
        XCTAssertEqual(tracker.aggregateState(for: [100, 200]), .working)
    }

    func testAggregateStateEmptyPIDsReturnsNil() {
        let tracker = SessionActivityTracker()
        XCTAssertNil(tracker.aggregateState(for: []))
    }

    func testAggregateStateIgnoresUnknownPIDs() {
        let tracker = SessionActivityTracker()
        tracker.handleEvent(makeEvent(type: "session_start", pid: 100))
        XCTAssertEqual(tracker.aggregateState(for: [100, 999]), .working)
    }

    // MARK: - Helpers

    private func makeEvent(type: String, pid: pid_t) -> HookEvent {
        HookEvent(eventType: type, pid: pid, sessionID: nil, cwd: nil, transcriptPath: nil, toolName: nil)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionActivityTrackerTests 2>&1 | tail -20`
Expected: Compilation error — `SessionActivityTracker` not defined.

- [ ] **Step 3: Implement SessionActivityTracker**

Create `Tempest/Hooks/SessionActivityTracker.swift`:

```swift
import Foundation

@MainActor @Observable
final class SessionActivityTracker {
    private var sessions: [pid_t: ActivityState] = [:]
    private var cleanupTimer: Timer?

    func handleEvent(_ event: HookEvent) {
        if event.eventType == "session_end" {
            sessions.removeValue(forKey: event.pid)
            return
        }
        sessions[event.pid] = ActivityState.from(eventType: event.eventType)
    }

    func activityState(for pid: pid_t) -> ActivityState? {
        sessions[pid]
    }

    func removeSession(pid: pid_t) {
        sessions.removeValue(forKey: pid)
    }

    /// Returns the most urgent state across the given PIDs, or nil if none are tracked.
    func aggregateState(for pids: [pid_t]) -> ActivityState? {
        pids.compactMap { sessions[$0] }.min()
    }

    // MARK: - Stale PID Cleanup

    func startCleanupTimer() {
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.cleanStaleSessions()
            }
        }
    }

    func stopCleanupTimer() {
        cleanupTimer?.invalidate()
        cleanupTimer = nil
    }

    private func cleanStaleSessions() {
        for pid in sessions.keys {
            if kill(pid, 0) != 0 {
                sessions.removeValue(forKey: pid)
            }
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionActivityTrackerTests 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat: add SessionActivityTracker with state machine and aggregation"
jj new
```

---

### Task 3: HookSettingsBuilder

**Files:**
- Create: `Tempest/Hooks/HookSettingsBuilder.swift`
- Create: `TempestTests/Hooks/HookSettingsBuilderTests.swift`

- [ ] **Step 1: Write failing tests**

In `TempestTests/Hooks/HookSettingsBuilderTests.swift`:

```swift
import XCTest
@testable import Tempest

final class HookSettingsBuilderTests: XCTestCase {

    func testGeneratesValidJSON() throws {
        let json = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/Applications/Tempest.app/Contents/MacOS/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        let data = Data(json.utf8)
        let parsed = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let hooks = parsed["hooks"] as! [String: Any]

        XCTAssertNotNil(hooks["SessionStart"])
        XCTAssertNotNil(hooks["SessionEnd"])
        XCTAssertNotNil(hooks["UserPromptSubmit"])
        XCTAssertNotNil(hooks["PreToolUse"])
        XCTAssertNotNil(hooks["Stop"])
        XCTAssertNotNil(hooks["Notification"])
        XCTAssertNotNil(hooks["PermissionRequest"])
    }

    func testHookCommandContainsBinaryPath() throws {
        let json = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/path/to/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        XCTAssertTrue(json.contains("/path/to/tempest-hook"))
    }

    func testHookCommandContainsSocketPath() throws {
        let json = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/path/to/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        XCTAssertTrue(json.contains("/tmp/tempest-501.sock"))
    }

    func testNotificationHooksHaveMatchers() throws {
        let json = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/path/to/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        let data = Data(json.utf8)
        let parsed = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let hooks = parsed["hooks"] as! [String: Any]
        let notifications = hooks["Notification"] as! [[String: Any]]

        XCTAssertEqual(notifications.count, 2)
        let matchers = notifications.compactMap { $0["matcher"] as? String }
        XCTAssertTrue(matchers.contains("idle_prompt"))
        XCTAssertTrue(matchers.contains("permission_prompt"))
    }

    func testWriteAndCleanupSettingsFile() throws {
        let path = HookSettingsBuilder.writeSettingsFile(
            hookBinaryPath: "/path/to/tempest-hook",
            socketPath: "/tmp/tempest-501.sock"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        // Verify it's valid JSON
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: data))

        // Cleanup
        HookSettingsBuilder.cleanupSettingsFile(at: path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/HookSettingsBuilderTests 2>&1 | tail -20`
Expected: Compilation error.

- [ ] **Step 3: Implement HookSettingsBuilder**

Create `Tempest/Hooks/HookSettingsBuilder.swift`:

```swift
import Foundation

enum HookSettingsBuilder {

    /// Build the JSON string for Claude's `--settings` parameter.
    static func buildSettingsJSON(hookBinaryPath: String, socketPath: String) -> String {
        // Each hook command: tempest-hook <event_type> <socket_path>
        func cmd(_ eventType: String) -> String {
            "\(hookBinaryPath) \(eventType) \(socketPath)"
        }

        let hooks: [String: Any] = [
            "hooks": [
                "SessionStart": [["type": "command", "command": cmd("session_start")]],
                "SessionEnd": [["type": "command", "command": cmd("session_end")]],
                "UserPromptSubmit": [["type": "command", "command": cmd("user_prompt")]],
                "PreToolUse": [["type": "command", "command": cmd("pre_tool_use")]],
                "Stop": [["type": "command", "command": cmd("stop")]],
                "Notification": [
                    ["type": "command", "matcher": "idle_prompt", "command": cmd("idle_prompt")],
                    ["type": "command", "matcher": "permission_prompt", "command": cmd("permission_prompt")]
                ],
                "PermissionRequest": [["type": "command", "command": cmd("permission_request")]]
            ]
        ]

        let data = try! JSONSerialization.data(withJSONObject: hooks, options: [.prettyPrinted, .sortedKeys])
        return String(data: data, encoding: .utf8)!
    }

    /// Write settings JSON to a temp file. Returns the file path.
    static func writeSettingsFile(hookBinaryPath: String, socketPath: String) -> String {
        let json = buildSettingsJSON(hookBinaryPath: hookBinaryPath, socketPath: socketPath)
        let path = NSTemporaryDirectory() + "tempest-hooks-\(UUID().uuidString).json"
        try! Data(json.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        return path
    }

    /// Delete a previously written settings file.
    static func cleanupSettingsFile(at path: String) {
        try? FileManager.default.removeItem(atPath: path)
    }

    /// Resolve the path to the tempest-hook binary bundled in the app.
    static var hookBinaryPath: String {
        let execURL = Bundle.main.executableURL!
        return execURL.deletingLastPathComponent().appendingPathComponent("tempest-hook").path
    }

    /// Resolve the socket path for this user.
    static var socketPath: String {
        "/tmp/tempest-\(getuid()).sock"
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/HookSettingsBuilderTests 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat: add HookSettingsBuilder for per-session --settings files"
jj new
```

---

### Task 4: HookEventListener (socket server)

**Files:**
- Create: `Tempest/Hooks/HookEventListener.swift`
- Create: `TempestTests/Hooks/HookEventListenerTests.swift`

- [ ] **Step 1: Write failing tests**

In `TempestTests/Hooks/HookEventListenerTests.swift`:

```swift
import XCTest
@testable import Tempest

final class HookEventListenerTests: XCTestCase {

    private var socketPath: String!

    override func setUp() {
        super.setUp()
        socketPath = NSTemporaryDirectory() + "test-tempest-\(UUID().uuidString).sock"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: socketPath)
        super.tearDown()
    }

    @MainActor
    func testStartAndStop() throws {
        let listener = HookEventListener(socketPath: socketPath)
        try listener.start { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))
        listener.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath))
    }

    @MainActor
    func testReceivesEvent() throws {
        let listener = HookEventListener(socketPath: socketPath)
        let expectation = expectation(description: "event received")

        var receivedEvent: HookEvent?
        try listener.start { event in
            receivedEvent = event
            expectation.fulfill()
        }

        // Send a test event via socket
        sendToSocket("""
        {"event_type":"session_start","pid":12345}
        """)

        wait(for: [expectation], timeout: 5)
        XCTAssertEqual(receivedEvent?.eventType, "session_start")
        XCTAssertEqual(receivedEvent?.pid, 12345)

        listener.stop()
    }

    @MainActor
    func testMalformedJSONIsDropped() throws {
        let listener = HookEventListener(socketPath: socketPath)
        let expectation = expectation(description: "valid event received")

        var eventCount = 0
        try listener.start { _ in
            eventCount += 1
            expectation.fulfill()
        }

        // Send garbage, then valid event
        sendToSocket("not json at all")
        sendToSocket("""
        {"event_type":"stop","pid":100}
        """)

        wait(for: [expectation], timeout: 5)
        XCTAssertEqual(eventCount, 1)

        listener.stop()
    }

    @MainActor
    func testCleansUpStaleSocketOnStart() throws {
        // Create a stale socket file
        FileManager.default.createFile(atPath: socketPath, contents: nil)
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))

        let listener = HookEventListener(socketPath: socketPath)
        try listener.start { _ in }
        // Should have unlinked stale and created new socket
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))
        listener.stop()
    }

    // MARK: - Helpers

    private func sendToSocket(_ message: String) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            socketPath.withCString { cstr in
                _ = memcpy(ptr, cstr, min(socketPath.utf8.count, MemoryLayout.size(ofValue: ptr.pointee))
                )
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                _ = connect(fd, sockPtr, addrLen)
            }
        }

        let data = message + "\n"
        _ = data.withCString { ptr in
            write(fd, ptr, data.utf8.count)
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/HookEventListenerTests 2>&1 | tail -20`
Expected: Compilation error.

- [ ] **Step 3: Implement HookEventListener**

Create `Tempest/Hooks/HookEventListener.swift`:

```swift
import Foundation

@MainActor
final class HookEventListener {
    private let socketPath: String
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var onEvent: ((HookEvent) -> Void)?

    init(socketPath: String) {
        self.socketPath = socketPath
    }

    func start(onEvent: @escaping (HookEvent) -> Void) throws {
        self.onEvent = onEvent

        // Clean up stale socket
        unlink(socketPath)

        // Create socket
        serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard serverFD >= 0 else {
            throw HookListenerError.socketCreationFailed
        }

        // Bind
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            socketPath.withCString { cstr in
                _ = memcpy(ptr, cstr, min(socketPath.utf8.count, MemoryLayout.size(ofValue: ptr.pointee)))
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(serverFD)
            throw HookListenerError.bindFailed
        }

        // Listen
        guard listen(serverFD, 5) == 0 else {
            Darwin.close(serverFD)
            throw HookListenerError.listenFailed
        }

        // Set non-blocking
        let flags = fcntl(serverFD, F_GETFL)
        _ = fcntl(serverFD, F_SETFL, flags | O_NONBLOCK)

        // Accept connections via GCD
        let source = DispatchSource.makeReadSource(fileDescriptor: serverFD, queue: .global())
        source.setEventHandler { [weak self] in
            self?.acceptConnection()
        }
        source.setCancelHandler { [serverFD = self.serverFD, socketPath = self.socketPath] in
            Darwin.close(serverFD)
            unlink(socketPath)
        }
        source.resume()
        acceptSource = source
    }

    func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        serverFD = -1
    }

    private func acceptConnection() {
        let clientFD = accept(serverFD, nil, nil)
        guard clientFD >= 0 else { return }

        // Read all data from client
        DispatchQueue.global().async { [weak self] in
            var buffer = Data()
            let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer { chunk.deallocate() }

            while true {
                let bytesRead = read(clientFD, chunk, 4096)
                if bytesRead <= 0 { break }
                buffer.append(chunk, count: bytesRead)
            }
            Darwin.close(clientFD)

            guard !buffer.isEmpty else { return }

            // Parse JSON
            let decoder = JSONDecoder()
            if let event = try? decoder.decode(HookEvent.self, from: buffer) {
                DispatchQueue.main.async {
                    self?.onEvent?(event)
                }
            }
        }
    }
}

enum HookListenerError: Error {
    case socketCreationFailed
    case bindFailed
    case listenFailed
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/HookEventListenerTests 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat: add HookEventListener Unix socket server"
jj new
```

---

### Task 5: tempest-hook CLI binary

**Files:**
- Create: `TempestHook/main.swift`
- Modify: `project.yml`

- [ ] **Step 1: Create the CLI binary source**

Create `TempestHook/main.swift`:

```swift
import Foundation

// tempest-hook <event_type> <socket_path>
// Reads JSON from stdin, injects event_type and pid, sends to socket.
// Always exits 0 — must never block Claude.

guard CommandLine.arguments.count >= 3 else {
    exit(0)
}

let eventType = CommandLine.arguments[1]
let socketPath = CommandLine.arguments[2]

// Quick-exit if socket doesn't exist
guard FileManager.default.fileExists(atPath: socketPath) else {
    exit(0)
}

// Read stdin
let stdinData = FileHandle.standardInput.readDataToEndOfFile()
var payload: [String: Any] = [:]

if !stdinData.isEmpty,
   let parsed = try? JSONSerialization.jsonObject(with: stdinData) as? [String: Any] {
    payload = parsed
}

// Inject event_type and pid
payload["event_type"] = eventType
// Hooks are invoked as child processes of Claude, so getppid() gives us Claude's PID
payload["pid"] = getppid()

// Serialize
guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
      var jsonString = String(data: jsonData, encoding: .utf8) else {
    exit(0)
}
jsonString += "\n"

// Connect to socket and send
let fd = socket(AF_UNIX, SOCK_STREAM, 0)
guard fd >= 0 else { exit(0) }
defer { close(fd) }

var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
    socketPath.withCString { cstr in
        _ = memcpy(ptr, cstr, min(socketPath.utf8.count, MemoryLayout.size(ofValue: ptr.pointee)))
    }
}

let connectResult = withUnsafePointer(to: &addr) { ptr in
    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
}
guard connectResult == 0 else { exit(0) }

_ = jsonString.withCString { ptr in
    write(fd, ptr, jsonString.utf8.count)
}

exit(0)
```

- [ ] **Step 2: Add TempestHook target to project.yml**

Add after the `Tempest` target in `project.yml`:

```yaml
  TempestHook:
    type: tool
    platform: macOS
    sources:
      - TempestHook
    settings:
      base:
        SWIFT_VERSION: "6.0"
        MACOSX_DEPLOYMENT_TARGET: "14.0"
```

Also add `TempestHook` as a dependency and a **Copy Files** post-build script to bundle the binary into the app. XcodeGen `type: tool` dependencies don't automatically copy into the app bundle, so we need an explicit copy step:

```yaml
    dependencies:
      - package: libghostty-spm
        product: GhosttyTerminal
      - target: TempestHook
    postCompileScripts:
      - script: |
          cp "${BUILT_PRODUCTS_DIR}/tempest-hook" "${BUILT_PRODUCTS_DIR}/Tempest.app/Contents/MacOS/tempest-hook"
        name: "Bundle tempest-hook"
```

And add it to the scheme build targets:

```yaml
    build:
      targets:
        Tempest: all
        TempestHook: all
        TempestTests: [test]
        TempestUITests: [test]
```

- [ ] **Step 3: Regenerate Xcode project**

Run: `cd /Users/mflower/tempest/workspaces/code-Tempest/activity-bubble && xcodegen generate`
Expected: Successfully generated project.

- [ ] **Step 4: Build to verify compilation**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: Build succeeds.

- [ ] **Step 5: Verify binary is bundled**

Run: `ls -la /Users/mflower/tempest/workspaces/code-Tempest/activity-bubble/build/Build/Products/Debug/Tempest.app/Contents/MacOS/ 2>/dev/null || echo "Build products not found — check after Xcode build"`
Expected: Both `Tempest` and `tempest-hook` binaries present (copied by the postCompileScript in project.yml).

- [ ] **Step 6: Commit**

```bash
jj describe -m "feat: add tempest-hook CLI binary target"
jj new
```

---

### Task 6: Update WorkspaceStatus and derivedWorkspaceStatus

**Files:**
- Modify: `Tempest/Models/WorkspaceStatus.swift`
- Modify: `Tempest/Models/PaneNode.swift:9-25` (PaneTab)
- Modify: `Tempest/Models/PaneNode.swift:207-230` (derivedWorkspaceStatus)
- Modify: `TempestTests/Models/PaneNodeTests.swift`

- [ ] **Step 1: Write failing tests for new activity-aware derived status**

Add to `TempestTests/Models/PaneNodeTests.swift`:

```swift
// MARK: - Activity-Aware Derived Status

func testDerivedStatusWorkingFromActivityState() {
    var tab = makeTab(kind: .claude, label: "Claude", isAlive: true)
    tab.activityState = .working
    let pane = makePane(tabs: [tab])
    let node = PaneNode.leaf(pane)
    XCTAssertEqual(node.derivedWorkspaceStatus, .working)
}

func testDerivedStatusNeedsInputFromActivityState() {
    var tab = makeTab(kind: .claude, label: "Claude", isAlive: true)
    tab.activityState = .needsInput
    let pane = makePane(tabs: [tab])
    let node = PaneNode.leaf(pane)
    XCTAssertEqual(node.derivedWorkspaceStatus, .needsInput)
}

func testDerivedStatusIdleFromActivityState() {
    var tab = makeTab(kind: .claude, label: "Claude", isAlive: true)
    tab.activityState = .idle
    let pane = makePane(tabs: [tab])
    let node = PaneNode.leaf(pane)
    XCTAssertEqual(node.derivedWorkspaceStatus, .idle)
}

func testDerivedStatusAggregatesMultipleActivityStates() {
    var tab1 = makeTab(kind: .claude, label: "Claude 1", isAlive: true)
    tab1.activityState = .working
    var tab2 = makeTab(kind: .claude, label: "Claude 2", isAlive: true)
    tab2.activityState = .needsInput
    let pane1 = makePane(tabs: [tab1])
    let pane2 = makePane(tabs: [tab2])
    let node = PaneNode.split(
        id: UUID(),
        children: [.leaf(pane1), .leaf(pane2)],
        ratios: [0.5, 0.5]
    )
    XCTAssertEqual(node.derivedWorkspaceStatus, .needsInput)
}

func testDerivedStatusFallsBackToRunningWithoutActivityState() {
    // No activityState set — should use existing isAlive-based logic
    let tab = makeTab(kind: .claude, label: "Claude", isAlive: true)
    let pane = makePane(tabs: [tab])
    let node = PaneNode.leaf(pane)
    XCTAssertEqual(node.derivedWorkspaceStatus, .working)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/PaneNodeTests 2>&1 | tail -20`
Expected: Compilation errors — `activityState` property and `.working`/`.needsInput` cases don't exist.

- [ ] **Step 3: Update WorkspaceStatus**

In `Tempest/Models/WorkspaceStatus.swift`, replace the entire file:

```swift
import Foundation

enum WorkspaceStatus: Equatable {
    case idle
    case working       // was .running — Claude is actively processing
    case needsInput    // new — Claude waiting for permission or user input
    case exited
    case error(String)

    /// Backwards-compatible alias during migration
    static let running: WorkspaceStatus = .working

    var isRunning: Bool {
        if case .working = self { return true }
        return false
    }

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}
```

- [ ] **Step 4: Add activityState to PaneTab**

In `Tempest/Models/PaneNode.swift`, add `activityState` to `PaneTab`:

```swift
struct PaneTab: Identifiable {
    let id: UUID
    let terminalState: TerminalViewState?
    let kind: PaneTabKind
    let label: String
    var isAlive: Bool
    var processID: pid_t?
    var activityState: ActivityState?

    init(id: UUID = UUID(), terminalState: TerminalViewState? = nil, kind: PaneTabKind, label: String, isAlive: Bool = true, processID: pid_t? = nil, activityState: ActivityState? = nil) {
        self.id = id
        self.terminalState = terminalState
        self.kind = kind
        self.label = label
        self.isAlive = isAlive
        self.processID = processID
        self.activityState = activityState
    }
}
```

- [ ] **Step 5: Update derivedWorkspaceStatus**

Replace the `derivedWorkspaceStatus` computed property in `PaneNode.swift`:

```swift
var derivedWorkspaceStatus: WorkspaceStatus {
    let panes = allPanes
    let allTabs = panes.flatMap { $0.tabs }
    let claudeTabs = allTabs.filter { $0.kind == .claude }

    if claudeTabs.isEmpty {
        return .idle
    }

    // Use activity states if available on any live tab
    let liveClaudeTabs = claudeTabs.filter { $0.isAlive }
    let activityStates = liveClaudeTabs.compactMap { $0.activityState }

    if let mostUrgent = activityStates.min() {
        switch mostUrgent {
        case .needsInput: return .needsInput
        case .working: return .working
        case .idle: return .idle
        }
    }

    // Fallback to existing isAlive-based logic
    if claudeTabs.contains(where: { $0.isAlive }) {
        return .working
    }

    return .exited
}
```

- [ ] **Step 6: Fix existing tests that reference .running**

In `TempestTests/Models/PaneNodeTests.swift`, update existing tests:
- `testDerivedStatusRunningWithLiveClaude` → expect `.working` instead of `.running`
- `testDerivedStatusRunningAcrossMultiplePanes` → expect `.working` instead of `.running`

- [ ] **Step 7: Run all PaneNode tests**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/PaneNodeTests 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 8: Commit**

```bash
jj describe -m "feat: update WorkspaceStatus and PaneTab with activity state support"
jj new
```

---

### Task 7: Update SessionManager to inject --settings

**Files:**
- Modify: `Tempest/Session/SessionManager.swift`
- Modify: `TempestTests/Session/SessionManagerTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `TempestTests/Session/SessionManagerTests.swift`:

```swift
func testBuildCommandWithSettingsPath() {
    var config = AppConfig()
    config.claudeArgs = ["--dangerously-skip-permissions"]
    let sm = SessionManager(config: config)
    let cmd = sm.buildCommandString(
        claudePath: "/usr/local/bin/claude",
        resume: false,
        settingsPath: "/tmp/tempest-hooks-abc.json"
    )
    XCTAssertEqual(cmd, "/usr/local/bin/claude --settings /tmp/tempest-hooks-abc.json --dangerously-skip-permissions")
}

func testBuildCommandResumeWithSettingsPath() {
    var config = AppConfig()
    config.claudeArgs = []
    let sm = SessionManager(config: config)
    let cmd = sm.buildCommandString(
        claudePath: "/usr/local/bin/claude",
        resume: true,
        settingsPath: "/tmp/tempest-hooks-abc.json"
    )
    XCTAssertEqual(cmd, "/usr/local/bin/claude -c --settings /tmp/tempest-hooks-abc.json")
}

func testBuildCommandResumeByIDWithSettingsPath() {
    var config = AppConfig()
    config.claudeArgs = ["--dangerously-skip-permissions"]
    let sm = SessionManager(config: config)
    let cmd = sm.buildCommandString(
        claudePath: "/usr/local/bin/claude",
        resumeSessionID: "abc-123",
        settingsPath: "/tmp/tempest-hooks-abc.json"
    )
    XCTAssertEqual(cmd, "/usr/local/bin/claude --resume abc-123 --settings /tmp/tempest-hooks-abc.json --dangerously-skip-permissions")
}

func testBuildCommandWithoutSettingsPath() {
    var config = AppConfig()
    config.claudeArgs = ["--dangerously-skip-permissions"]
    let sm = SessionManager(config: config)
    let cmd = sm.buildCommandString(
        claudePath: "/usr/local/bin/claude",
        resume: false,
        settingsPath: nil
    )
    XCTAssertEqual(cmd, "/usr/local/bin/claude --dangerously-skip-permissions")
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionManagerTests 2>&1 | tail -20`
Expected: Compilation error — no `settingsPath` parameter.

- [ ] **Step 3: Update SessionManager**

Add `settingsPath` parameter to the `buildCommandString` methods (with `nil` default so existing call sites still compile). Do NOT change the return types of `createNewSession` etc. — that would break `WorkspaceDetailView` until Task 9. Instead, add a new method that both creates a session AND writes the settings file, returning both values. The existing methods remain unchanged.

Add to `SessionManager.swift`:

```swift
    /// Create a new session with hook settings injected. Returns terminal state and settings file path.
    func createNewHookedSession(in workspacePath: URL) throws -> (TerminalViewState, String) {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let settingsPath = HookSettingsBuilder.writeSettingsFile(
            hookBinaryPath: HookSettingsBuilder.hookBinaryPath,
            socketPath: HookSettingsBuilder.socketPath
        )
        let command = buildCommandString(claudePath: claudePath, resume: false, settingsPath: settingsPath)
        return (makeTerminalState(command: command, workingDirectory: workspacePath.path), settingsPath)
    }

    /// Resume last session with hook settings injected.
    func createResumeHookedSession(in workspacePath: URL) throws -> (TerminalViewState, String) {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let settingsPath = HookSettingsBuilder.writeSettingsFile(
            hookBinaryPath: HookSettingsBuilder.hookBinaryPath,
            socketPath: HookSettingsBuilder.socketPath
        )
        let command = buildCommandString(claudePath: claudePath, resume: true, settingsPath: settingsPath)
        return (makeTerminalState(command: command, workingDirectory: workspacePath.path), settingsPath)
    }

    /// Resume specific session by ID with hook settings injected.
    func createResumeHookedSessionByID(_ sessionID: String, in workspacePath: URL) throws -> (TerminalViewState, String) {
        let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
        let settingsPath = HookSettingsBuilder.writeSettingsFile(
            hookBinaryPath: HookSettingsBuilder.hookBinaryPath,
            socketPath: HookSettingsBuilder.socketPath
        )
        let command = buildCommandString(claudePath: claudePath, resumeSessionID: sessionID, settingsPath: settingsPath)
        return (makeTerminalState(command: command, workingDirectory: workspacePath.path), settingsPath)
    }

    func cleanupSettingsFile(at path: String?) {
        guard let path else { return }
        HookSettingsBuilder.cleanupSettingsFile(at: path)
    }
```

Update the existing `buildCommandString` methods to accept an optional `settingsPath` (default `nil`):

```swift
    nonisolated func buildCommandString(claudePath: String, resume: Bool, settingsPath: String? = nil) -> String {
        var parts = [claudePath]
        if resume {
            parts.append("-c")
        }
        if let settingsPath {
            parts.append("--settings")
            parts.append(settingsPath)
        }
        parts.append(contentsOf: config.claudeArgs)
        return parts.joined(separator: " ")
    }

    nonisolated func buildCommandString(claudePath: String, resumeSessionID: String, settingsPath: String? = nil) -> String {
        var parts = [claudePath]
        parts.append("--resume")
        parts.append(resumeSessionID)
        if let settingsPath {
            parts.append("--settings")
            parts.append(settingsPath)
        }
        parts.append(contentsOf: config.claudeArgs)
        return parts.joined(separator: " ")
    }
```

The existing `createNewSession`, `createResumeSession`, etc. remain unchanged — existing callers still compile. Task 9 will switch callers to use the `*Hooked*` variants.

- [ ] **Step 4: Update existing SessionManager tests for new return type**

The existing tests call `buildCommandString` which hasn't changed its signature for the no-settingsPath case. They should still pass. Verify.

- [ ] **Step 5: Run all SessionManager tests**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing TempestTests/SessionManagerTests 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 6: Commit**

```bash
jj describe -m "feat: inject --settings into Claude launch commands"
jj new
```

---

### Task 8: Update views for new status states

**Files:**
- Modify: `Tempest/Views/SidebarView.swift:104-122`
- Modify: `Tempest/Views/PaneView.swift:133-167`
- Modify: `Tempest/Views/WorkspaceDetailView.swift:589-620`

- [ ] **Step 1: Update StatusDot in SidebarView**

Replace the `StatusDot` view in `SidebarView.swift`:

```swift
struct StatusDot: View {
    let status: WorkspaceStatus

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .opacity(status == .idle ? 0.3 : 1.0)
    }

    private var color: Color {
        switch status {
        case .idle: return .gray
        case .working: return .green
        case .needsInput: return .red
        case .exited: return .yellow
        case .error: return .red
        }
    }
}
```

- [ ] **Step 2: Update tab indicator in PaneView**

Replace the status circle in `paneTabButton` in `PaneView.swift`:

```swift
Circle()
    .fill(tabIndicatorColor(tab: tab))
    .frame(width: 5, height: 5)
```

Add the helper method to `PaneView`:

```swift
private func tabIndicatorColor(tab: PaneTab) -> Color {
    if let state = tab.activityState {
        switch state {
        case .working: return .green
        case .needsInput: return .red
        case .idle: return .gray
        }
    }
    return tab.isAlive ? .green : .yellow
}
```

- [ ] **Step 3: Update StatusBadge in WorkspaceDetailView**

Update the `StatusBadge` label and color computed properties:

```swift
private var label: String {
    switch status {
    case .idle: return "IDLE"
    case .working: return "WORKING"
    case .needsInput: return "NEEDS INPUT"
    case .exited: return "EXITED"
    case .error: return "ERROR"
    }
}

private var color: Color {
    switch status {
    case .idle: return .gray
    case .working: return .green
    case .needsInput: return .red
    case .exited: return .yellow
    case .error: return .red
    }
}
```

- [ ] **Step 4: Build to verify compilation**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: Build succeeds.

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat: update UI views for new activity status states"
jj new
```

---

### Task 9: Wire everything together

**Files:**
- Modify: `Tempest/TempestApp.swift`
- Modify: `Tempest/Views/ContentView.swift`
- Modify: `Tempest/Views/WorkspaceDetailView.swift`
- Modify: `Tempest/Models/PaneNode.swift` (add `settingsFilePath` to PaneTab)

- [ ] **Step 1: Add settingsFilePath to PaneTab**

In `PaneNode.swift`, add `settingsFilePath` to PaneTab for cleanup tracking:

```swift
struct PaneTab: Identifiable {
    let id: UUID
    let terminalState: TerminalViewState?
    let kind: PaneTabKind
    let label: String
    var isAlive: Bool
    var processID: pid_t?
    var activityState: ActivityState?
    var settingsFilePath: String?  // path to temp --settings JSON file, cleaned up on close

    init(id: UUID = UUID(), terminalState: TerminalViewState? = nil, kind: PaneTabKind, label: String, isAlive: Bool = true, processID: pid_t? = nil, activityState: ActivityState? = nil, settingsFilePath: String? = nil) {
        self.id = id
        self.terminalState = terminalState
        self.kind = kind
        self.label = label
        self.isAlive = isAlive
        self.processID = processID
        self.activityState = activityState
        self.settingsFilePath = settingsFilePath
    }
}
```

- [ ] **Step 2: Add HookEventListener and SessionActivityTracker to TempestApp**

In `TempestApp.swift`, add state properties:

```swift
@State private var hookListener = HookEventListener(socketPath: HookSettingsBuilder.socketPath)
@State private var activityTracker = SessionActivityTracker()
```

In the `.task` block, after `sessionStateManager.startAutoSave()`, add:

```swift
// Start hook event listener
do {
    try hookListener.start { [activityTracker] event in
        activityTracker.handleEvent(event)
    }
    activityTracker.startCleanupTimer()
} catch {
    print("Warning: HookEventListener failed to start: \(error)")
}
```

In `applicationWillTerminate`, stop the listener. Add `hookListener` as a property on `AppDelegate`:

```swift
class AppDelegate: NSObject, NSApplicationDelegate {
    var sessionStateManager: SessionStateManager?
    var hookListener: HookEventListener?

    func applicationWillTerminate(_ notification: Notification) {
        sessionStateManager?.saveCurrentState()
        hookListener?.stop()
    }
}
```

And in the `.task` block, connect it:

```swift
appDelegate.hookListener = hookListener
```

Pass `activityTracker` to `ContentView`:

```swift
ContentView(manager: manager, activityTracker: activityTracker)
```

- [ ] **Step 3: Thread activityTracker through ContentView**

In `ContentView.swift`, add the parameter and pass to `WorkspaceDetailView`:

```swift
struct ContentView: View {
    @Bindable var manager: WorkspaceManager
    let activityTracker: SessionActivityTracker

    // ... in body, where WorkspaceDetailView is created:
    WorkspaceDetailView(workspace: ws, manager: manager, activityTracker: activityTracker)
}
```

- [ ] **Step 4: Update WorkspaceDetailView — add activityTracker and switch to hooked session methods**

Add the parameter:

```swift
struct WorkspaceDetailView: View {
    let workspace: TempestWorkspace
    @Bindable var manager: WorkspaceManager
    let activityTracker: SessionActivityTracker
    // ... rest of existing @State properties ...
```

Replace the `addClaudeTab` method. Switch from `createNewSession` / `createResumeSession` to the hooked variants:

```swift
private func addClaudeTab(resume: Bool) {
    guard let sm = sessionManager else { return }
    do {
        claudeCounter += 1
        let (state, settingsPath) = resume
            ? try sm.createResumeHookedSession(in: workspace.path)
            : try sm.createNewHookedSession(in: workspace.path)
        let label = resume
            ? (claudeCounter == 1 ? "Resume" : "Resume \(claudeCounter)")
            : (claudeCounter == 1 ? "Session" : "Session \(claudeCounter)")
        var tab = PaneTab(terminalState: state, kind: .claude, label: label)
        tab.settingsFilePath = settingsPath

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }

        addTabToFocusedPane(tab)
        updateWorkspaceStatus()
        syncPaneStateToManager()
    } catch {
        errorMessage = error.localizedDescription
    }
}
```

Similarly update `restoreClaudeTab` to use `createResumeHookedSessionByID` / `createResumeHookedSession`.

- [ ] **Step 5: Add activity state sync timer**

The `activityTracker` updates state when hook events arrive, but we need to push those changes into the PaneTab tree. Since PaneTab doesn't observe the tracker directly (it's an immutable struct in an immutable tree), we poll on a short timer.

Note on PID tracking: `PaneTab.processID` is not currently set anywhere in the codebase — it exists but is never populated. The hook events use `getppid()` which gives the Claude process PID. We need to match hook PIDs to tabs. The approach: hooks include `cwd` in the event. Each workspace has a unique `workspace.path`. We can match events to workspaces by `cwd`, then to the specific tab by PID once we capture it.

For PID capture: after the terminal process launches via libghostty, the PID isn't directly exposed through a callback. Use a deferred check: in the sync timer, use `TerminalViewState`'s underlying process ID. If libghostty doesn't expose this, fall back to scanning `/proc` or using the hook's `cwd` field to correlate. The simplest approach: since each hook event includes `pid`, and `SessionActivityTracker` maps `pid → state`, we don't need to know the PID on the PaneTab at all — we just need to check ALL tracked PIDs whose `cwd` matches this workspace path.

Add `cwd` tracking to `SessionActivityTracker`:

```swift
// In SessionActivityTracker, also track cwd per session:
private var sessionCWDs: [pid_t: String] = [:]

func handleEvent(_ event: HookEvent) {
    if event.eventType == "session_end" {
        sessions.removeValue(forKey: event.pid)
        sessionCWDs.removeValue(forKey: event.pid)
        return
    }
    sessions[event.pid] = ActivityState.from(eventType: event.eventType)
    if let cwd = event.cwd {
        sessionCWDs[event.pid] = cwd
    }
}

/// Returns PIDs associated with a given working directory.
func pids(forCWD cwd: String) -> [pid_t] {
    sessionCWDs.filter { $0.value == cwd }.map { $0.key }
}
```

Add a 1-second timer in `WorkspaceDetailView.onAppear`:

```swift
.onAppear {
    sessionManager = SessionManager(config: manager.config)
    restoreSavedState()
    startActivitySyncTimer()
}
```

```swift
@State private var activitySyncTimer: Timer?

private func startActivitySyncTimer() {
    activitySyncTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
        Task { @MainActor in
            syncActivityStates()
        }
    }
}

private func syncActivityStates() {
    guard let node = rootNode else { return }

    // Get all PIDs tracked for this workspace's working directory
    let workspacePIDs = activityTracker.pids(forCWD: workspace.path.path)
    guard !workspacePIDs.isEmpty else { return }

    // Compute aggregate state from all PIDs for this workspace
    let aggregateState = activityTracker.aggregateState(for: workspacePIDs)

    // Update all live Claude tabs in this workspace with the per-PID or aggregate state
    var newNode = node
    var updated = false
    for pane in node.allPanes {
        for tab in pane.tabs where tab.kind == .claude && tab.isAlive {
            // For per-tab state: try to match by PID if available, otherwise use aggregate
            let tabState: ActivityState?
            if let pid = tab.processID {
                tabState = activityTracker.activityState(for: pid)
            } else {
                // No PID on tab — use aggregate workspace state
                tabState = aggregateState
            }

            if let state = tabState, tab.activityState != state {
                newNode = newNode.updatingPane(id: pane.id) { p in
                    if let idx = p.tabs.firstIndex(where: { $0.id == tab.id }) {
                        p.tabs[idx].activityState = state
                    }
                }
                updated = true
            }
        }
    }
    if updated {
        rootNode = newNode
        updateWorkspaceStatus()
        syncPaneStateToManager()
    }
}
```

Invalidate the timer when the view disappears:

```swift
.onDisappear {
    activitySyncTimer?.invalidate()
    activitySyncTimer = nil
}
```

- [ ] **Step 6: Clean up settings files on tab close**

In `closeTab`, before removing the tab, clean up its settings file:

```swift
private func closeTab(_ tabID: UUID, inPane paneID: UUID) {
    guard let node = rootNode else { return }
    guard let pane = node.findPane(id: paneID) else { return }

    // Clean up settings file for this tab
    if let tab = pane.tabs.first(where: { $0.id == tabID }) {
        sessionManager?.cleanupSettingsFile(at: tab.settingsFilePath)
    }

    // ... rest of existing closeTab logic ...
}
```

- [ ] **Step 7: Build and verify**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: Build succeeds.

- [ ] **Step 8: Run full test suite**

Run: `xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: All tests PASS.

- [ ] **Step 9: Commit**

```bash
jj describe -m "feat: wire hook listener, activity tracker, and UI together"
jj new
```

---

### Task 10: Manual testing and polish

- [ ] **Step 1: Build and launch Tempest**

Run: `xcodebuild build -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' && open build/Build/Products/Debug/Tempest.app`

- [ ] **Step 2: Verify tempest-hook binary is bundled**

Run: `ls -la build/Build/Products/Debug/Tempest.app/Contents/MacOS/`
Expected: Both `Tempest` and `tempest-hook` present.

- [ ] **Step 3: Start a Claude session and verify working state (green)**

Open a workspace, start a new Claude session. While Claude is processing a request, the tab indicator and sidebar dot should be green.

- [ ] **Step 4: Trigger permission prompt and verify needs input state (red)**

Run Claude without `--dangerously-skip-permissions` (or temporarily remove it from config) to trigger a permission prompt. The bubble should turn red.

- [ ] **Step 5: Wait for Claude to finish and verify idle state (gray)**

After Claude finishes its turn and shows the prompt, the bubble should turn gray.

- [ ] **Step 6: Test multiple sessions in one workspace**

Open two Claude sessions. Put one in needs-input state and the other working. Sidebar bubble should show red (highest priority).

- [ ] **Step 7: Kill a Claude process and verify cleanup**

Force-kill a Claude process (`kill -9 <pid>`). Within 30 seconds, the stale session should be cleaned up.

- [ ] **Step 8: Verify graceful degradation**

Delete or rename the `tempest-hook` binary temporarily. Start a Claude session. It should work normally with the old green/yellow indicators (no activity state data).

- [ ] **Step 9: Commit any polish fixes**

```bash
jj describe -m "fix: polish activity bubble integration"
jj new
```
