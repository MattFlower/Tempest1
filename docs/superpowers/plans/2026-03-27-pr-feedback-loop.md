# PR Feedback Loop Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Automate PR review comment handling — Tempest monitors GitHub for inline review comments, routes them to Claude via a Channel MCP server, and presents Claude's fixes and draft replies for human approval.

**Architecture:** HTTP server over a Unix domain socket bridges Tempest (Swift) and a TypeScript/Bun Channel MCP server. Tempest polls GitHub, pushes events via SSE, receives drafts via POST. A new Dashboard view shows drafts for approval. DiffScope gains a `singleCommit` case.

**Tech Stack:** Swift 6 / SwiftUI (Tempest app), TypeScript / Bun (channel server), MCP SDK (`@modelcontextprotocol/sdk`), GitHub CLI (`gh`), Unix domain sockets

**Spec:** `docs/superpowers/specs/2026-03-27-pr-feedback-loop-design.md`

---

## File Structure

### New files (Swift — Tempest app)

| File | Responsibility |
|------|---------------|
| `Tempest/PRFeedback/PRDraft.swift` | `PRDraft`, `CommentMetadata`, `DraftStatus` data models |
| `Tempest/PRFeedback/PRMonitorState.swift` | `PRMonitorState` model + `StoredComment` for poller tracking |
| `Tempest/PRFeedback/DraftManager.swift` | Holds all drafts, coordinates approval/dismiss/edit flows |
| `Tempest/PRFeedback/PRPoller.swift` | Per-workspace GitHub polling via `gh api` |
| `Tempest/PRFeedback/PRSocketServer.swift` | HTTP-over-Unix-socket server (SSE + POST endpoints) |
| `Tempest/PRFeedback/ChannelSettingsBuilder.swift` | Writes MCP config for channel server, extends session setup |
| `Tempest/PRFeedback/DashboardView.swift` | Main dashboard replacing "coming soon" stub |
| `Tempest/PRFeedback/DraftCardView.swift` | Individual draft card (comment, reply, actions) |
| `Tempest/PRFeedback/DashboardHeaderView.swift` | PR info bar with "Check Now" button |

### New files (TypeScript — channel server)

| File | Responsibility |
|------|---------------|
| `TempestChannel/channel.ts` | MCP channel server — bridges socket ↔ Claude stdio |
| `TempestChannel/package.json` | Dependencies (`@modelcontextprotocol/sdk`) |

### Modified files

| File | Change |
|------|--------|
| `Tempest/DiffView/Models/DiffModels.swift:77-87` | Add `singleCommit(ref:)` case to `DiffScope` |
| `Tempest/VCS/GitProvider.swift:48-60` | Handle `singleCommit` in `diff()` switch |
| `Tempest/VCS/JJProvider.swift:48-54` | Handle `singleCommit` in `diff()` |
| `Tempest/DiffView/Views/FileTreeView.swift:18-21` | Add scope button for single commit drafts |
| `Tempest/Views/WorkspaceDetailView.swift:61-68` | Replace dashboard stub with `DashboardView` |
| `Tempest/Workspace/WorkspaceManager.swift` | Add `draftManager` and `prPollers` properties |
| `Tempest/Session/SessionManager.swift:67-78` | Add `--dangerously-load-development-channels` flag support |
| `project.yml` | No change needed — `TempestChannel/` is not a Swift target; it's bundled via post-compile script |

### Test files

| File | What it tests |
|------|--------------|
| `TempestTests/PRDraftTests.swift` | Data model construction, status transitions |
| `TempestTests/DraftManagerTests.swift` | Draft creation from POST data, enrichment, edit, approval flow |
| `TempestTests/PRPollerTests.swift` | Comment parsing, dedup, filtering |
| `TempestTests/PRSocketServerTests.swift` | HTTP request parsing, SSE formatting, routing |
| `TempestTests/ChannelSettingsBuilderTests.swift` | Settings JSON generation with MCP config |
| `TempestTests/DiffScopeTests.swift` | SingleCommit scope label, git/jj command generation |

---

## Task 0: Data Models

**Files:**
- Create: `Tempest/PRFeedback/PRDraft.swift`
- Create: `Tempest/PRFeedback/PRMonitorState.swift`
- Test: `TempestTests/PRDraftTests.swift`

- [ ] **Step 1: Write failing tests for PRDraft and related types**

```swift
// TempestTests/PRDraftTests.swift
import XCTest
@testable import Tempest

final class PRDraftTests: XCTestCase {
    func testDraftCreation() {
        let metadata = CommentMetadata(
            author: "reviewer1",
            body: "Fix the nil case",
            path: "Sources/Auth/Login.swift",
            line: 42,
            commentID: 12345
        )
        let draft = PRDraft(
            workspaceName: "auth-refactor",
            repo: "owner/repo",
            prNumber: 47,
            prURL: "https://github.com/owner/repo/pull/47",
            nodeID: "PRRC_kwDOABC456",
            replyText: "Good catch",
            hasCodeChange: true,
            commitDescription: "Add nil guard",
            commitRef: "qvsvumyl",
            commentMetadata: metadata
        )
        XCTAssertEqual(draft.status, .pending)
        XCTAssertEqual(draft.nodeID, "PRRC_kwDOABC456")
        XCTAssertTrue(draft.hasCodeChange)
    }

    func testDraftStatusTransitions() {
        var draft = PRDraft(
            workspaceName: "ws",
            repo: "o/r",
            prNumber: 1,
            prURL: "url",
            nodeID: "N1",
            replyText: "reply",
            hasCodeChange: false,
            commitDescription: nil,
            commitRef: nil,
            commentMetadata: CommentMetadata(author: "a", body: "b", path: nil, line: nil, commentID: 1)
        )
        XCTAssertEqual(draft.status, .pending)
        draft.status = .approved
        XCTAssertEqual(draft.status, .approved)
        draft.status = .sent
        XCTAssertEqual(draft.status, .sent)
    }

    func testDraftReplyEditable() {
        var draft = PRDraft(
            workspaceName: "ws",
            repo: "o/r",
            prNumber: 1,
            prURL: "url",
            nodeID: "N1",
            replyText: "original",
            hasCodeChange: false,
            commitDescription: nil,
            commitRef: nil,
            commentMetadata: CommentMetadata(author: "a", body: "b", path: nil, line: nil, commentID: 1)
        )
        draft.replyText = "edited"
        XCTAssertEqual(draft.replyText, "edited")
    }

    func testDraftStatusFailed() {
        var draft = PRDraft(
            workspaceName: "ws",
            repo: "o/r",
            prNumber: 1,
            prURL: "url",
            nodeID: "N1",
            replyText: "reply",
            hasCodeChange: true,
            commitDescription: "fix",
            commitRef: "abc123",
            commentMetadata: CommentMetadata(author: "a", body: "b", path: nil, line: nil, commentID: 1)
        )
        draft.status = .failed("Push failed: merge conflict")
        if case .failed(let msg) = draft.status {
            XCTAssertTrue(msg.contains("merge conflict"))
        } else {
            XCTFail("Expected failed status")
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/PRDraftTests 2>&1 | tail -20`
Expected: Compilation error — types not defined

- [ ] **Step 3: Implement data models**

```swift
// Tempest/PRFeedback/PRDraft.swift
import Foundation

struct PRDraft: Identifiable, Sendable {
    let id: UUID
    let workspaceName: String
    let repo: String
    let prNumber: Int
    let prURL: String
    let nodeID: String
    var replyText: String
    let hasCodeChange: Bool
    let commitDescription: String?
    let commitRef: String?
    let commentMetadata: CommentMetadata
    var status: DraftStatus
    let createdAt: Date

    init(
        workspaceName: String,
        repo: String,
        prNumber: Int,
        prURL: String,
        nodeID: String,
        replyText: String,
        hasCodeChange: Bool,
        commitDescription: String?,
        commitRef: String?,
        commentMetadata: CommentMetadata
    ) {
        self.id = UUID()
        self.workspaceName = workspaceName
        self.repo = repo
        self.prNumber = prNumber
        self.prURL = prURL
        self.nodeID = nodeID
        self.replyText = replyText
        self.hasCodeChange = hasCodeChange
        self.commitDescription = commitDescription
        self.commitRef = commitRef
        self.commentMetadata = commentMetadata
        self.status = .pending
        self.createdAt = Date()
    }
}

struct CommentMetadata: Sendable {
    let author: String
    let body: String
    let path: String?
    let line: Int?
    let commentID: Int
}

enum DraftStatus: Sendable, Equatable {
    case pending
    case approved
    case sent
    case failed(String)
}
```

```swift
// Tempest/PRFeedback/PRMonitorState.swift
import Foundation

struct PRMonitorState: Sendable {
    let workspaceName: String
    let repo: String      // "owner/repo" format
    let prNumber: Int
    let prURL: String
    let prOwner: String   // GitHub login of the PR author (for filtering)
    var seenCommentIDs: Set<String>
    var lastPoll: Date
    var isActive: Bool

    /// Full comment data stored for enriching drafts later
    var storedComments: [String: StoredComment]  // keyed by node_id
}

struct StoredComment: Sendable {
    let nodeID: String
    let commentID: Int
    let author: String
    let body: String
    let path: String?
    let line: Int?
    let diffHunk: String?
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/PRDraftTests 2>&1 | tail -20`
Expected: All 4 tests pass

- [ ] **Step 5: Commit**

```bash
jj describe -m "Add PRDraft, CommentMetadata, DraftStatus, and PRMonitorState data models"
jj new
```

---

## Task 1: DiffScope Extension

**Files:**
- Modify: `Tempest/DiffView/Models/DiffModels.swift:77-87`
- Modify: `Tempest/VCS/GitProvider.swift:48-60`
- Modify: `Tempest/VCS/JJProvider.swift:48-54`
- Test: `TempestTests/DiffScopeTests.swift`

- [ ] **Step 1: Write failing tests for singleCommit scope**

```swift
// TempestTests/DiffScopeTests.swift
import XCTest
@testable import Tempest

final class DiffScopeTests: XCTestCase {
    func testSingleCommitLabel() {
        let scope = DiffScope.singleCommit(ref: "qvsvumyl")
        XCTAssertEqual(scope.label, "Commit: qvsvu…")
    }

    func testSingleCommitEquality() {
        let a = DiffScope.singleCommit(ref: "abc123")
        let b = DiffScope.singleCommit(ref: "abc123")
        let c = DiffScope.singleCommit(ref: "def456")
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    func testSingleCommitNotEqualToOtherScopes() {
        let single = DiffScope.singleCommit(ref: "abc")
        XCTAssertNotEqual(single, .currentChange)
        XCTAssertNotEqual(single, .sinceTrunk)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/DiffScopeTests 2>&1 | tail -20`
Expected: Compilation error — `singleCommit` case doesn't exist

- [ ] **Step 3: Add singleCommit case to DiffScope**

In `Tempest/DiffView/Models/DiffModels.swift`, update the enum:

```swift
enum DiffScope: Sendable, Equatable {
    case currentChange
    case sinceTrunk
    case singleCommit(ref: String)

    var label: String {
        switch self {
        case .currentChange: return "Current Change"
        case .sinceTrunk: return "Since Trunk"
        case .singleCommit(let ref):
            let truncated = ref.count > 5 ? String(ref.prefix(5)) + "…" : ref
            return "Commit: \(truncated)"
        }
    }
}
```

- [ ] **Step 4: Update GitProvider.diff() to handle singleCommit**

In `Tempest/VCS/GitProvider.swift`, add a case to the switch in `diff()`:

```swift
case .singleCommit(let ref):
    return try await runGit(args: ["diff", "\(ref)^..\(ref)", "-U\(contextLines)"], in: workspace.path)
```

- [ ] **Step 5: Update JJProvider.diff() to handle singleCommit**

In `Tempest/VCS/JJProvider.swift`, replace the if-statement with a switch:

```swift
func diff(for workspace: TempestWorkspace, contextLines: Int = 50, scope: DiffScope = .currentChange) async throws -> String {
    var args = ["diff", "--git", "--context", "\(contextLines)"]
    switch scope {
    case .currentChange:
        break  // default behavior
    case .sinceTrunk:
        args += ["--from", "roots(trunk()..@)-"]
    case .singleCommit(let ref):
        args += ["-r", ref]
    }
    return try await runJJ(args: args, in: workspace.path)
}
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/DiffScopeTests 2>&1 | tail -20`
Expected: All 3 tests pass

- [ ] **Step 7: Commit**

```bash
jj describe -m "Add singleCommit scope to DiffScope with git and jj support"
jj new
```

---

## Task 2: HTTP-over-Unix-Socket Server

**Files:**
- Create: `Tempest/PRFeedback/PRSocketServer.swift`
- Test: `TempestTests/PRSocketServerTests.swift`

- [ ] **Step 1: Write failing tests for HTTP parsing and SSE formatting**

```swift
// TempestTests/PRSocketServerTests.swift
import XCTest
@testable import Tempest

final class PRSocketServerTests: XCTestCase {
    func testParseHTTPRequestLine() {
        let raw = "GET /workspace/my-ws/events HTTP/1.1\r\nHost: localhost\r\n\r\n"
        let parsed = HTTPRequest.parse(Data(raw.utf8))
        XCTAssertEqual(parsed?.method, "GET")
        XCTAssertEqual(parsed?.path, "/workspace/my-ws/events")
    }

    func testParseHTTPPostWithBody() {
        let body = #"{"node_id":"N1","reply_text":"ok","has_code_change":false}"#
        let raw = "POST /workspace/my-ws/draft HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        let parsed = HTTPRequest.parse(Data(raw.utf8))
        XCTAssertEqual(parsed?.method, "POST")
        XCTAssertEqual(parsed?.path, "/workspace/my-ws/draft")
        XCTAssertEqual(parsed?.body, body)
    }

    func testExtractWorkspaceName() {
        XCTAssertEqual(PRSocketServer.extractWorkspace(from: "/workspace/auth-refactor/events"), "auth-refactor")
        XCTAssertEqual(PRSocketServer.extractWorkspace(from: "/workspace/my-ws/draft"), "my-ws")
        XCTAssertNil(PRSocketServer.extractWorkspace(from: "/other/path"))
    }

    func testSSEEventFormatting() {
        let json = #"{"node_id":"N1","author":"rev","body":"fix this"}"#
        let sse = PRSocketServer.formatSSE(event: "review_comment", data: json)
        XCTAssertEqual(sse, "event: review_comment\ndata: \(json)\n\n")
    }

    func testHTTPResponseFormatting() {
        let response = HTTPResponse.ok(body: "accepted")
        let raw = response.serialize()
        XCTAssertTrue(raw.contains("HTTP/1.1 200 OK"))
        XCTAssertTrue(raw.contains("accepted"))
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/PRSocketServerTests 2>&1 | tail -20`
Expected: Compilation error — types not defined

- [ ] **Step 3: Implement HTTP parsing helpers and the socket server**

```swift
// Tempest/PRFeedback/PRSocketServer.swift
import Foundation

// MARK: - HTTP Request/Response types

struct HTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: String?

    static func parse(_ data: Data) -> HTTPRequest? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }
        let parts = raw.components(separatedBy: "\r\n\r\n")
        guard let headerSection = parts.first else { return nil }
        let lines = headerSection.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let tokens = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard tokens.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if kv.count == 2 { headers[kv[0].lowercased()] = kv[1] }
        }

        let body = parts.count > 1 ? parts.dropFirst().joined(separator: "\r\n\r\n") : nil
        return HTTPRequest(method: tokens[0], path: tokens[1], headers: headers, body: body?.isEmpty == true ? nil : body)
    }
}

struct HTTPResponse: Sendable {
    let statusCode: Int
    let statusText: String
    let headers: [String: String]
    let body: String?

    static func ok(body: String) -> HTTPResponse {
        HTTPResponse(statusCode: 200, statusText: "OK",
                     headers: ["Content-Type": "text/plain", "Content-Length": "\(body.utf8.count)"],
                     body: body)
    }

    static func notFound() -> HTTPResponse {
        HTTPResponse(statusCode: 404, statusText: "Not Found", headers: [:], body: "Not Found")
    }

    static func sseHeaders() -> HTTPResponse {
        HTTPResponse(statusCode: 200, statusText: "OK",
                     headers: ["Content-Type": "text/event-stream", "Cache-Control": "no-cache", "Connection": "keep-alive"],
                     body: nil)
    }

    func serialize() -> Data {
        var result = "HTTP/1.1 \(statusCode) \(statusText)\r\n"
        for (k, v) in headers { result += "\(k): \(v)\r\n" }
        result += "\r\n"
        if let body { result += body }
        return Data(result.utf8)
    }
}

// MARK: - Socket Server

/// HTTP server over a Unix domain socket for channel server communication.
/// NOT @MainActor — uses GCD for socket I/O.
final class PRSocketServer: @unchecked Sendable {
    private let socketPath: String
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?

    /// Connected SSE clients keyed by workspace name
    private let clientsLock = NSLock()
    private var sseClients: [String: [Int32]] = [:]

    /// Called on MainActor when a draft POST arrives
    var onDraftReceived: (@MainActor @Sendable (String, DraftPostBody) -> Void)?

    init(socketPath: String = "~/.tempest/pr-channel.sock") {
        self.socketPath = NSString(string: socketPath).expandingTildeInPath
    }

    static func extractWorkspace(from path: String) -> String? {
        // /workspace/{name}/events or /workspace/{name}/draft
        let parts = path.split(separator: "/")
        guard parts.count == 3, parts[0] == "workspace" else { return nil }
        return String(parts[1])
    }

    static func formatSSE(event: String, data: String) -> String {
        "event: \(event)\ndata: \(data)\n\n"
    }

    func start() throws {
        // Ensure directory exists
        let dir = (socketPath as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        // Clean up stale socket
        unlink(socketPath)

        // Create socket
        serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard serverFD >= 0 else { throw PRSocketServerError.socketCreationFailed }

        // Set permissions (0600 — owner only)
        // (Applied after bind since bind creates the file)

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
            throw PRSocketServerError.bindFailed
        }

        // Set socket file permissions to 0600
        chmod(socketPath, 0o600)

        // Listen
        guard listen(serverFD, 10) == 0 else {
            Darwin.close(serverFD)
            throw PRSocketServerError.listenFailed
        }

        // Non-blocking
        let flags = fcntl(serverFD, F_GETFL)
        _ = fcntl(serverFD, F_SETFL, flags | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: serverFD, queue: .global())
        source.setEventHandler { [weak self] in
            self?.acceptConnection()
        }
        source.setCancelHandler { [socketPath] in
            Darwin.close(serverFD)
            unlink(socketPath)
        }
        source.resume()
        acceptSource = source
    }

    func stop() {
        // Close all SSE clients
        clientsLock.lock()
        for fds in sseClients.values {
            for fd in fds { Darwin.close(fd) }
        }
        sseClients.removeAll()
        clientsLock.unlock()

        acceptSource?.cancel()
        acceptSource = nil
        serverFD = -1
    }

    /// Push an SSE event to all connected clients for a workspace
    func sendEvent(workspace: String, event: String, data: String) {
        let sse = Self.formatSSE(event: event, data: data)
        let sseData = Data(sse.utf8)

        clientsLock.lock()
        let fds = sseClients[workspace] ?? []
        clientsLock.unlock()

        var closedFDs: [Int32] = []
        for fd in fds {
            let written = sseData.withUnsafeBytes { ptr in
                write(fd, ptr.baseAddress!, sseData.count)
            }
            if written <= 0 { closedFDs.append(fd) }
        }

        if !closedFDs.isEmpty {
            clientsLock.lock()
            sseClients[workspace]?.removeAll { closedFDs.contains($0) }
            clientsLock.unlock()
            for fd in closedFDs { Darwin.close(fd) }
        }
    }

    // MARK: - Private

    private func acceptConnection() {
        let clientFD = accept(serverFD, nil, nil)
        guard clientFD >= 0 else { return }

        DispatchQueue.global().async { [weak self] in
            self?.handleClient(fd: clientFD)
        }
    }

    private func handleClient(fd: Int32) {
        // Read full request with timeout
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var buffer = Data()
        let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: 8192)
        defer { chunk.deallocate() }

        // Read until we have headers + body
        while true {
            let bytesRead = read(fd, chunk, 8192)
            if bytesRead <= 0 { break }
            buffer.append(chunk, count: bytesRead)
            // Check if we have complete headers
            if let raw = String(data: buffer, encoding: .utf8),
               raw.contains("\r\n\r\n") {
                // Check content-length for body
                if let req = HTTPRequest.parse(buffer),
                   let clStr = req.headers["content-length"],
                   let cl = Int(clStr) {
                    let headerEnd = raw.range(of: "\r\n\r\n")!.upperBound
                    let bodyReceived = raw[headerEnd...].utf8.count
                    if bodyReceived >= cl { break }
                } else {
                    break
                }
            }
        }

        guard let request = HTTPRequest.parse(buffer) else {
            Darwin.close(fd)
            return
        }

        guard let workspace = Self.extractWorkspace(from: request.path) else {
            let resp = HTTPResponse.notFound()
            let data = resp.serialize()
            data.withUnsafeBytes { write(fd, $0.baseAddress!, data.count) }
            Darwin.close(fd)
            return
        }

        if request.method == "GET" && request.path.hasSuffix("/events") {
            // SSE connection — send headers and keep alive
            let resp = HTTPResponse.sseHeaders()
            let data = resp.serialize()
            data.withUnsafeBytes { _ = write(fd, $0.baseAddress!, data.count) }

            clientsLock.lock()
            sseClients[workspace, default: []].append(fd)
            clientsLock.unlock()
            // Don't close fd — it stays open for SSE
        } else if request.method == "POST" && request.path.hasSuffix("/draft") {
            // Draft submission
            if let body = request.body,
               let bodyData = body.data(using: .utf8),
               let draft = try? JSONDecoder().decode(DraftPostBody.self, from: bodyData) {
                let callback = onDraftReceived
                Task { @MainActor in
                    callback?(workspace, draft)
                }
                let resp = HTTPResponse.ok(body: "accepted")
                let data = resp.serialize()
                data.withUnsafeBytes { _ = write(fd, $0.baseAddress!, data.count) }
            } else {
                let resp = HTTPResponse(statusCode: 400, statusText: "Bad Request", headers: [:], body: "Invalid draft body")
                let data = resp.serialize()
                data.withUnsafeBytes { _ = write(fd, $0.baseAddress!, data.count) }
            }
            Darwin.close(fd)
        } else {
            let resp = HTTPResponse.notFound()
            let data = resp.serialize()
            data.withUnsafeBytes { _ = write(fd, $0.baseAddress!, data.count) }
            Darwin.close(fd)
        }
    }
}

/// JSON body received from channel server POST /workspace/{name}/draft
struct DraftPostBody: Codable, Sendable {
    let nodeID: String
    let replyText: String
    let hasCodeChange: Bool
    let commitDescription: String?
    let commitRef: String?

    enum CodingKeys: String, CodingKey {
        case nodeID = "node_id"
        case replyText = "reply_text"
        case hasCodeChange = "has_code_change"
        case commitDescription = "commit_description"
        case commitRef = "commit_ref"
    }
}

enum PRSocketServerError: Error {
    case socketCreationFailed
    case bindFailed
    case listenFailed
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/PRSocketServerTests 2>&1 | tail -20`
Expected: All 5 tests pass

- [ ] **Step 5: Commit**

```bash
jj describe -m "Add HTTP-over-Unix-socket server for channel communication"
jj new
```

---

## Task 3: Channel MCP Server (TypeScript)

**Files:**
- Create: `TempestChannel/channel.ts`
- Create: `TempestChannel/package.json`
- Modify: `project.yml` (add post-compile script to install deps and bundle)

- [ ] **Step 1: Create package.json**

```json
{
  "name": "tempest-channel",
  "version": "0.0.1",
  "private": true,
  "dependencies": {
    "@modelcontextprotocol/sdk": "^1.12.0"
  }
}
```

- [ ] **Step 2: Install dependencies**

Run: `cd TempestChannel && bun install`
Expected: `node_modules/` created, lockfile written

- [ ] **Step 3: Write channel.ts**

```typescript
#!/usr/bin/env bun
import { Server } from '@modelcontextprotocol/sdk/server/index.js'
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js'
import { ListToolsRequestSchema, CallToolRequestSchema } from '@modelcontextprotocol/sdk/types.js'
import { connect } from 'net'

const SOCKET_PATH = process.env.TEMPEST_SOCKET_PATH || '~/.tempest/pr-channel.sock'
const WORKSPACE = process.env.TEMPEST_WORKSPACE || 'default'

const resolvedSocket = SOCKET_PATH.replace('~', process.env.HOME || '')

// --- MCP Server Setup ---

const mcp = new Server(
  { name: 'tempest-pr', version: '0.0.1' },
  {
    capabilities: {
      experimental: { 'claude/channel': {} },
      tools: {},
    },
    instructions: `You are monitoring a pull request for review comments. Events arrive as <channel source="tempest-pr"> containing PR review comments from code reviewers.

When you receive a review comment:
1. Read and assess the comment: does it request a code change, ask a question, or make a suggestion you disagree with?
2. If a code change is warranted:
   a. Ensure clean repo state. For jj: check if the current change is empty and unnamed with \`jj status\`; if not, run \`jj new\`. For git: ensure the working directory is clean with \`git status\`.
   b. Implement the fix.
   c. Commit with a descriptive message. For jj: \`jj describe -m "message"\`. For git: \`git add <files> && git commit -m "message"\`.
   d. Get the commit ref. For jj: \`jj log -r @ --no-graph -T change_id\`. For git: \`git rev-parse HEAD\`.
   e. Call submit_draft with has_code_change: true and the commit_ref.
3. If it's a question: call submit_draft with has_code_change: false and a reply that answers the question.
4. If you disagree with the suggestion: call submit_draft with has_code_change: false and a reply explaining why the current approach is correct.

IMPORTANT: Never push code or post replies to GitHub directly. Always use submit_draft.`,
  },
)

// --- Tool: submit_draft ---

mcp.setRequestHandler(ListToolsRequestSchema, async () => ({
  tools: [{
    name: 'submit_draft',
    description: 'Submit a draft reply to a PR review comment for human approval. The reply will NOT be posted until approved.',
    inputSchema: {
      type: 'object' as const,
      properties: {
        node_id: { type: 'string', description: 'GitHub node_id of the comment being replied to (from the channel event)' },
        reply_text: { type: 'string', description: 'The drafted reply text' },
        has_code_change: { type: 'boolean', description: 'Whether you made a commit for this' },
        commit_description: { type: 'string', description: 'What you changed and why (only if has_code_change is true)' },
        commit_ref: { type: 'string', description: 'The jj change-id or git SHA of the commit (only if has_code_change is true)' },
      },
      required: ['node_id', 'reply_text', 'has_code_change'],
    },
  }],
}))

mcp.setRequestHandler(CallToolRequestSchema, async (req) => {
  if (req.params.name === 'submit_draft') {
    const args = req.params.arguments as {
      node_id: string
      reply_text: string
      has_code_change: boolean
      commit_description?: string
      commit_ref?: string
    }

    try {
      await postDraft(args)
      return { content: [{ type: 'text', text: 'Draft submitted for review. It will be posted after human approval.' }] }
    } catch (err) {
      return { content: [{ type: 'text', text: `Failed to submit draft: ${err}` }], isError: true }
    }
  }
  throw new Error(`Unknown tool: ${req.params.name}`)
})

// --- Socket Communication ---

async function postDraft(draft: {
  node_id: string
  reply_text: string
  has_code_change: boolean
  commit_description?: string
  commit_ref?: string
}): Promise<void> {
  const body = JSON.stringify({
    node_id: draft.node_id,
    reply_text: draft.reply_text,
    has_code_change: draft.has_code_change,
    commit_description: draft.commit_description ?? null,
    commit_ref: draft.commit_ref ?? null,
  })

  return new Promise((resolve, reject) => {
    const sock = connect(resolvedSocket, () => {
      const request = [
        `POST /workspace/${WORKSPACE}/draft HTTP/1.1`,
        `Content-Length: ${Buffer.byteLength(body)}`,
        `Content-Type: application/json`,
        '',
        body,
      ].join('\r\n')
      sock.write(request)
    })

    let response = ''
    sock.on('data', (data) => { response += data.toString() })
    sock.on('end', () => {
      if (response.includes('200')) resolve()
      else reject(new Error(`Server responded: ${response.split('\r\n')[0]}`))
    })
    sock.on('error', reject)
  })
}

// --- SSE Listener (receives events from Tempest) ---

function connectSSE(): void {
  const sock = connect(resolvedSocket, () => {
    const request = [
      `GET /workspace/${WORKSPACE}/events HTTP/1.1`,
      `Accept: text/event-stream`,
      '',
      '',
    ].join('\r\n')
    sock.write(request)
  })

  let buffer = ''
  let headersParsed = false

  sock.on('data', (data) => {
    buffer += data.toString()

    // Skip HTTP headers on first chunk
    if (!headersParsed) {
      const headerEnd = buffer.indexOf('\r\n\r\n')
      if (headerEnd === -1) return
      buffer = buffer.slice(headerEnd + 4)
      headersParsed = true
    }

    // Parse SSE events
    const events = buffer.split('\n\n')
    buffer = events.pop() || ''  // last chunk may be incomplete

    for (const event of events) {
      if (!event.trim()) continue
      const lines = event.split('\n')
      let eventType = ''
      let eventData = ''
      for (const line of lines) {
        if (line.startsWith('event: ')) eventType = line.slice(7)
        else if (line.startsWith('data: ')) eventData = line.slice(6)
      }
      if (eventType && eventData) {
        forwardToChannel(eventType, eventData)
      }
    }
  })

  sock.on('error', () => {
    // Reconnect after delay
    setTimeout(connectSSE, 5000)
  })

  sock.on('close', () => {
    setTimeout(connectSSE, 5000)
  })
}

async function forwardToChannel(eventType: string, data: string): Promise<void> {
  try {
    const parsed = JSON.parse(data)
    await mcp.notification({
      method: 'notifications/claude/channel',
      params: {
        content: `Review comment from @${parsed.author} on ${parsed.path || 'PR'}${parsed.line ? `:${parsed.line}` : ''}:\n\n${parsed.body}`,
        meta: {
          node_id: parsed.node_id,
          author: parsed.author,
          path: parsed.path || '',
          line: String(parsed.line || ''),
          event_type: eventType,
        },
      },
    })
  } catch (err) {
    // Log to stderr (visible in Claude Code debug logs) but don't crash
    console.error(`Failed to forward event: ${err}`)
  }
}

// --- Start ---

await mcp.connect(new StdioServerTransport())
connectSSE()
```

- [ ] **Step 4: Add bundle script to project.yml**

Add a second post-compile script to `Tempest` target after the existing tempest-hook one:

```yaml
- script: |
    CHANNEL_SRC="${SRCROOT}/TempestChannel"
    CHANNEL_DST="${BUILT_PRODUCTS_DIR}/Tempest.app/Contents/Resources/TempestChannel"
    mkdir -p "${CHANNEL_DST}"
    cp "${CHANNEL_SRC}/channel.ts" "${CHANNEL_DST}/"
    cp "${CHANNEL_SRC}/package.json" "${CHANNEL_DST}/"
    if [ -d "${CHANNEL_SRC}/node_modules" ]; then
      cp -R "${CHANNEL_SRC}/node_modules" "${CHANNEL_DST}/"
    fi
  name: "Bundle TempestChannel"
```

- [ ] **Step 5: Test channel server locally**

Run: `cd TempestChannel && bun run channel.ts` (it will fail to connect to socket — that's expected)
Expected: Process starts, outputs MCP initialization to stdout, then errors on socket connection
Verify: No TypeScript compilation errors

- [ ] **Step 6: Commit**

```bash
jj describe -m "Add TempestChannel MCP server for PR feedback channel"
jj new
```

---

## Task 4: Draft Manager

**Files:**
- Create: `Tempest/PRFeedback/DraftManager.swift`
- Test: `TempestTests/DraftManagerTests.swift`

- [ ] **Step 1: Write failing tests**

```swift
// TempestTests/DraftManagerTests.swift
import XCTest
@testable import Tempest

@MainActor
final class DraftManagerTests: XCTestCase {
    func testAddDraft() {
        let manager = DraftManager()
        let comment = StoredComment(
            nodeID: "N1", commentID: 123, author: "rev",
            body: "fix this", path: "File.swift", line: 10, diffHunk: nil
        )
        let monitor = PRMonitorState(
            workspaceName: "ws", repo: "o/r", prNumber: 1, prURL: "url",
            prOwner: "me", seenCommentIDs: ["N1"], lastPoll: Date(), isActive: true,
            storedComments: ["N1": comment]
        )
        let body = DraftPostBody(
            nodeID: "N1", replyText: "Fixed", hasCodeChange: true,
            commitDescription: "Fix it", commitRef: "abc"
        )
        manager.addDraft(from: body, workspace: "ws", monitor: monitor)
        XCTAssertEqual(manager.drafts.count, 1)
        XCTAssertEqual(manager.drafts[0].commentMetadata.commentID, 123)
        XCTAssertEqual(manager.drafts[0].status, .pending)
    }

    func testDraftsForWorkspace() {
        let manager = DraftManager()
        let comment = StoredComment(
            nodeID: "N1", commentID: 1, author: "a", body: "b",
            path: nil, line: nil, diffHunk: nil
        )
        let monitor = PRMonitorState(
            workspaceName: "ws1", repo: "o/r", prNumber: 1, prURL: "url",
            prOwner: "me", seenCommentIDs: ["N1"], lastPoll: Date(), isActive: true,
            storedComments: ["N1": comment]
        )
        let body = DraftPostBody(
            nodeID: "N1", replyText: "reply", hasCodeChange: false,
            commitDescription: nil, commitRef: nil
        )
        manager.addDraft(from: body, workspace: "ws1", monitor: monitor)
        manager.addDraft(from: body, workspace: "ws1", monitor: monitor)

        XCTAssertEqual(manager.drafts(for: "ws1").count, 2)
        XCTAssertEqual(manager.drafts(for: "ws2").count, 0)
    }

    func testPendingDrafts() {
        let manager = DraftManager()
        let comment = StoredComment(
            nodeID: "N1", commentID: 1, author: "a", body: "b",
            path: nil, line: nil, diffHunk: nil
        )
        let monitor = PRMonitorState(
            workspaceName: "ws", repo: "o/r", prNumber: 1, prURL: "url",
            prOwner: "me", seenCommentIDs: ["N1"], lastPoll: Date(), isActive: true,
            storedComments: ["N1": comment]
        )
        let body = DraftPostBody(
            nodeID: "N1", replyText: "reply", hasCodeChange: false,
            commitDescription: nil, commitRef: nil
        )
        manager.addDraft(from: body, workspace: "ws", monitor: monitor)
        manager.addDraft(from: body, workspace: "ws", monitor: monitor)
        XCTAssertEqual(manager.pendingDrafts(for: "ws").count, 2)

        manager.drafts[0].status = .sent
        XCTAssertEqual(manager.pendingDrafts(for: "ws").count, 1)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/DraftManagerTests 2>&1 | tail -20`
Expected: Compilation error — `DraftManager` not defined

- [ ] **Step 3: Implement DraftManager**

```swift
// Tempest/PRFeedback/DraftManager.swift
import Foundation

@MainActor @Observable
final class DraftManager {
    var drafts: [PRDraft] = []

    func addDraft(from body: DraftPostBody, workspace: String, monitor: PRMonitorState) {
        let stored = monitor.storedComments[body.nodeID]
        let metadata = CommentMetadata(
            author: stored?.author ?? "unknown",
            body: stored?.body ?? "",
            path: stored?.path,
            line: stored?.line,
            commentID: stored?.commentID ?? 0
        )
        let draft = PRDraft(
            workspaceName: workspace,
            repo: monitor.repo,
            prNumber: monitor.prNumber,
            prURL: monitor.prURL,
            nodeID: body.nodeID,
            replyText: body.replyText,
            hasCodeChange: body.hasCodeChange,
            commitDescription: body.commitDescription,
            commitRef: body.commitRef,
            commentMetadata: metadata
        )
        drafts.append(draft)
    }

    func drafts(for workspace: String) -> [PRDraft] {
        drafts.filter { $0.workspaceName == workspace }
    }

    func pendingDrafts(for workspace: String) -> [PRDraft] {
        drafts.filter { $0.workspaceName == workspace && $0.status == .pending }
    }

    func dismiss(draftID: UUID) {
        drafts.removeAll { $0.id == draftID }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/DraftManagerTests 2>&1 | tail -20`
Expected: All 3 tests pass

- [ ] **Step 5: Commit**

```bash
jj describe -m "Add DraftManager for storing and managing PR draft replies"
jj new
```

---

## Task 5: PR Poller

**Files:**
- Create: `Tempest/PRFeedback/PRPoller.swift`
- Test: `TempestTests/PRPollerTests.swift`

- [ ] **Step 1: Write failing tests for comment parsing and dedup**

```swift
// TempestTests/PRPollerTests.swift
import XCTest
@testable import Tempest

final class PRPollerTests: XCTestCase {
    func testParseGitHubComment() throws {
        let json = """
        {
            "id": 12345,
            "node_id": "PRRC_kwDOABC456",
            "user": {"login": "reviewer1"},
            "body": "Fix the nil case",
            "path": "Sources/Auth/Login.swift",
            "line": 42,
            "diff_hunk": "@@ -40,6 +40,8 @@"
        }
        """
        let data = Data(json.utf8)
        let comment = try JSONDecoder().decode(GitHubReviewComment.self, from: data)
        XCTAssertEqual(comment.nodeID, "PRRC_kwDOABC456")
        XCTAssertEqual(comment.id, 12345)
        XCTAssertEqual(comment.user.login, "reviewer1")
        XCTAssertEqual(comment.path, "Sources/Auth/Login.swift")
    }

    func testFilterSeenComments() {
        let comments = [
            GitHubReviewComment(id: 1, nodeID: "N1", user: .init(login: "a"), body: "b", path: "p", line: 1, diffHunk: "d"),
            GitHubReviewComment(id: 2, nodeID: "N2", user: .init(login: "a"), body: "b", path: "p", line: 2, diffHunk: "d"),
            GitHubReviewComment(id: 3, nodeID: "N3", user: .init(login: "a"), body: "b", path: "p", line: 3, diffHunk: "d"),
        ]
        let seen: Set<String> = ["N1", "N3"]
        let filtered = PRPoller.filterNew(comments: comments, seen: seen, prOwner: "other")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0].nodeID, "N2")
    }

    func testFilterOutPROwner() {
        let comments = [
            GitHubReviewComment(id: 1, nodeID: "N1", user: .init(login: "me"), body: "b", path: "p", line: 1, diffHunk: "d"),
            GitHubReviewComment(id: 2, nodeID: "N2", user: .init(login: "reviewer"), body: "b", path: "p", line: 2, diffHunk: "d"),
        ]
        let filtered = PRPoller.filterNew(comments: comments, seen: [], prOwner: "me")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0].user.login, "reviewer")
    }

    func testConvertToStoredComment() {
        let ghComment = GitHubReviewComment(id: 99, nodeID: "N99", user: .init(login: "rev"), body: "fix", path: "f.swift", line: 5, diffHunk: "@@")
        let stored = ghComment.toStoredComment()
        XCTAssertEqual(stored.nodeID, "N99")
        XCTAssertEqual(stored.commentID, 99)
        XCTAssertEqual(stored.author, "rev")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/PRPollerTests 2>&1 | tail -20`
Expected: Compilation error — types not defined

- [ ] **Step 3: Implement PRPoller**

```swift
// Tempest/PRFeedback/PRPoller.swift
import Foundation

/// GitHub API comment model
struct GitHubReviewComment: Codable, Sendable {
    let id: Int
    let nodeID: String
    let user: GitHubUser
    let body: String
    let path: String?
    let line: Int?
    let diffHunk: String?

    enum CodingKeys: String, CodingKey {
        case id
        case nodeID = "node_id"
        case user, body, path, line
        case diffHunk = "diff_hunk"
    }

    func toStoredComment() -> StoredComment {
        StoredComment(
            nodeID: nodeID,
            commentID: id,
            author: user.login,
            body: body,
            path: path,
            line: line,
            diffHunk: diffHunk
        )
    }
}

struct GitHubUser: Codable, Sendable {
    let login: String
}

/// Polls GitHub for new review comments on a PR.
@MainActor
final class PRPoller {
    private let pathResolver = PathResolver()
    private var timer: Timer?
    private let interval: TimeInterval

    var onNewComments: ((_ workspace: String, _ comments: [GitHubReviewComment]) -> Void)?

    init(interval: TimeInterval = 60) {
        self.interval = interval
    }

    func startPolling(monitor: PRMonitorState) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.poll(workspace: monitor.workspaceName, repo: monitor.repo, prNumber: monitor.prNumber)
            }
        }
        // Also poll immediately
        Task {
            await poll(workspace: monitor.workspaceName, repo: monitor.repo, prNumber: monitor.prNumber)
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func pollNow(monitor: PRMonitorState) async {
        await poll(workspace: monitor.workspaceName, repo: monitor.repo, prNumber: monitor.prNumber)
    }

    static func filterNew(comments: [GitHubReviewComment], seen: Set<String>, prOwner: String) -> [GitHubReviewComment] {
        comments.filter { comment in
            !seen.contains(comment.nodeID) && comment.user.login != prOwner
        }
    }

    // MARK: - Private

    private func poll(workspace: String, repo: String, prNumber: Int) async {
        do {
            let ghPath = try pathResolver.resolve(binary: "gh", configuredPath: nil)
            let output = try await runCommand(
                ghPath,
                args: ["api", "repos/\(repo)/pulls/\(prNumber)/comments", "--paginate"],
                in: URL(fileURLWithPath: NSHomeDirectory())
            )
            let data = Data(output.utf8)
            let comments = try JSONDecoder().decode([GitHubReviewComment].self, from: data)
            if !comments.isEmpty {
                onNewComments?(workspace, comments)
            }
        } catch {
            // Silently skip failed polls — will retry next interval
        }
    }

    private func runCommand(_ binary: String, args: [String], in directory: URL) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw PRPollerError.commandFailed(binary, process.terminationStatus)
        }
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

enum PRPollerError: Error {
    case commandFailed(String, Int32)
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/PRPollerTests 2>&1 | tail -20`
Expected: All 4 tests pass

- [ ] **Step 5: Commit**

```bash
jj describe -m "Add PRPoller for GitHub review comment polling"
jj new
```

---

## Task 6: Channel Settings Builder

**Files:**
- Create: `Tempest/PRFeedback/ChannelSettingsBuilder.swift`
- Modify: `Tempest/Session/SessionManager.swift`
- Test: `TempestTests/ChannelSettingsBuilderTests.swift`

- [ ] **Step 1: Write failing tests**

```swift
// TempestTests/ChannelSettingsBuilderTests.swift
import XCTest
@testable import Tempest

final class ChannelSettingsBuilderTests: XCTestCase {
    func testBuildSettingsJSON() throws {
        let json = ChannelSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: "/path/to/hook",
            socketPath: "/tmp/test.sock",
            channelServerPath: "/path/to/channel.ts",
            channelSocketPath: "/path/to/pr-channel.sock",
            workspaceName: "my-workspace"
        )
        // Should contain hook config
        XCTAssertTrue(json.contains("hooks"))
        // Should contain MCP server config
        XCTAssertTrue(json.contains("mcpServers"))
        XCTAssertTrue(json.contains("tempest-pr"))
        XCTAssertTrue(json.contains("my-workspace"))
        XCTAssertTrue(json.contains("channel.ts"))
    }

    func testChannelServerPath() {
        let path = ChannelSettingsBuilder.channelServerPath
        XCTAssertTrue(path.hasSuffix("TempestChannel/channel.ts"))
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/ChannelSettingsBuilderTests 2>&1 | tail -20`
Expected: Compilation error — `ChannelSettingsBuilder` not defined

- [ ] **Step 3: Implement ChannelSettingsBuilder**

```swift
// Tempest/PRFeedback/ChannelSettingsBuilder.swift
import Foundation

enum ChannelSettingsBuilder {

    /// Build settings JSON that includes both hooks AND the channel MCP server.
    static func buildSettingsJSON(
        hookBinaryPath: String,
        socketPath: String,
        channelServerPath: String,
        channelSocketPath: String,
        workspaceName: String
    ) -> String {
        // Start with the standard hook settings
        let hookSettings = HookSettingsBuilder.buildSettingsJSON(
            hookBinaryPath: hookBinaryPath,
            socketPath: socketPath
        )

        // Parse to add MCP server config
        guard var dict = try? JSONSerialization.jsonObject(with: Data(hookSettings.utf8)) as? [String: Any] else {
            return hookSettings
        }

        // Add MCP server for channel
        dict["mcpServers"] = [
            "tempest-pr": [
                "command": "bun",
                "args": [channelServerPath],
                "env": [
                    "TEMPEST_SOCKET_PATH": channelSocketPath,
                    "TEMPEST_WORKSPACE": workspaceName
                ]
            ]
        ]

        let data = try! JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
        return String(data: data, encoding: .utf8)!.replacingOccurrences(of: "\\/", with: "/")
    }

    /// Write settings file. Returns path.
    static func writeSettingsFile(
        hookBinaryPath: String,
        socketPath: String,
        channelSocketPath: String,
        workspaceName: String
    ) -> String {
        let json = buildSettingsJSON(
            hookBinaryPath: hookBinaryPath,
            socketPath: socketPath,
            channelServerPath: channelServerPath,
            channelSocketPath: channelSocketPath,
            workspaceName: workspaceName
        )
        let path = NSTemporaryDirectory() + "tempest-channel-\(UUID().uuidString).json"
        try! Data(json.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        return path
    }

    /// Path to bundled channel.ts
    static var channelServerPath: String {
        Bundle.main.resourceURL!
            .appendingPathComponent("TempestChannel")
            .appendingPathComponent("channel.ts")
            .path
    }

    /// Socket path for the HTTP-over-socket server
    static var channelSocketPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.tempest/pr-channel.sock"
    }
}
```

- [ ] **Step 4: Add channel-aware session creation to SessionManager**

Add to `SessionManager.swift`:

```swift
/// Create a new session with hooks AND channel MCP server for PR monitoring.
func createNewChannelSession(workspaceName: String, in workspacePath: URL) throws -> (TerminalViewState, String) {
    let claudePath = try pathResolver.resolve(binary: "claude", configuredPath: config.claudePath)
    let settingsPath = ChannelSettingsBuilder.writeSettingsFile(
        hookBinaryPath: HookSettingsBuilder.hookBinaryPath,
        socketPath: HookSettingsBuilder.socketPath,
        channelSocketPath: ChannelSettingsBuilder.channelSocketPath,
        workspaceName: workspaceName
    )
    var command = buildCommandString(claudePath: claudePath, resume: false, settingsPath: settingsPath)
    command += " --dangerously-load-development-channels server:tempest-pr"
    return (makeTerminalState(command: command, workingDirectory: workspacePath.path), settingsPath)
}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/ChannelSettingsBuilderTests 2>&1 | tail -20`
Expected: All 2 tests pass

- [ ] **Step 6: Commit**

```bash
jj describe -m "Add ChannelSettingsBuilder and channel-aware session creation"
jj new
```

---

## Task 7: Dashboard View

**Files:**
- Create: `Tempest/PRFeedback/DashboardView.swift`
- Create: `Tempest/PRFeedback/DraftCardView.swift`
- Create: `Tempest/PRFeedback/DashboardHeaderView.swift`
- Modify: `Tempest/Views/WorkspaceDetailView.swift:61-68`

- [ ] **Step 1: Create DashboardHeaderView**

```swift
// Tempest/PRFeedback/DashboardHeaderView.swift
import SwiftUI

struct DashboardHeaderView: View {
    let monitor: PRMonitorState?
    let onCheckNow: () -> Void

    var body: some View {
        if let monitor {
            HStack {
                HStack(spacing: 8) {
                    Text("PR #\(monitor.prNumber)")
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                    Text(monitor.repo)
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                HStack(spacing: 12) {
                    Text("Last checked: \(monitor.lastPoll, style: .relative) ago")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Button("Check Now", action: onCheckNow)
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }
}
```

- [ ] **Step 2: Create DraftCardView**

```swift
// Tempest/PRFeedback/DraftCardView.swift
import SwiftUI

struct DraftCardView: View {
    @Binding var draft: PRDraft
    let onApprove: () -> Void
    let onDismiss: () -> Void
    let onViewDiff: () -> Void

    @State private var isEditing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header: status + file info
            HStack {
                statusBadge
                Text("@\(draft.commentMetadata.author)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                if let path = draft.commentMetadata.path {
                    Text("on")
                        .foregroundStyle(.tertiary)
                        .font(.caption)
                    Text("\(path)\(draft.commentMetadata.line.map { ":\($0)" } ?? "")")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(draft.createdAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(10)

            Divider()

            // Original comment
            VStack(alignment: .leading, spacing: 4) {
                Text("REVIEW COMMENT")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text(draft.commentMetadata.body)
                    .font(.callout)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.3))

            Divider()

            // Draft reply
            VStack(alignment: .leading, spacing: 4) {
                Text("DRAFT REPLY")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                if isEditing {
                    TextEditor(text: $draft.replyText)
                        .font(.callout)
                        .frame(minHeight: 60)
                        .scrollContentBackground(.hidden)
                        .background(.quaternary.opacity(0.2))
                        .cornerRadius(4)
                    HStack {
                        Button("Save") { isEditing = false }
                            .controlSize(.small)
                        Button("Cancel") { isEditing = false }
                            .controlSize(.small)
                    }
                } else {
                    Text(draft.replyText)
                        .font(.callout)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.2))
                        .cornerRadius(4)
                }
            }
            .padding(10)

            // Code change indicator
            if draft.hasCodeChange {
                Divider()
                HStack {
                    Image(systemName: "diamond.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                    Text("Code change:")
                        .foregroundStyle(.green)
                        .font(.caption)
                    Text(draft.commitDescription ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("View Diff") { onViewDiff() }
                        .font(.caption)
                        .controlSize(.small)
                }
                .padding(10)
                .background(.green.opacity(0.05))
            } else {
                Divider()
                HStack {
                    Image(systemName: "bubble.left")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    Text("Reply only — no code change")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                .padding(10)
            }

            // Actions (only for pending)
            if draft.status == .pending {
                Divider()
                HStack(spacing: 8) {
                    Button("Approve") { onApprove() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    Button("Edit Reply") { isEditing = true }
                        .controlSize(.small)
                    Button("Dismiss") { onDismiss() }
                        .controlSize(.small)
                }
                .padding(10)
            }

            // Failed error
            if case .failed(let message) = draft.status {
                Divider()
                Text(message)
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red.opacity(0.05))
            }
        }
        .background(.quaternary.opacity(0.15))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderColor, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch draft.status {
        case .pending:
            Label("PENDING", systemImage: "circle.fill")
                .font(.caption2.bold())
                .foregroundStyle(.orange)
        case .approved:
            Label("APPROVED", systemImage: "circle.fill")
                .font(.caption2.bold())
                .foregroundStyle(.blue)
        case .sent:
            Label("SENT", systemImage: "circle.fill")
                .font(.caption2.bold())
                .foregroundStyle(.green)
        case .failed:
            Label("FAILED", systemImage: "circle.fill")
                .font(.caption2.bold())
                .foregroundStyle(.red)
        }
    }

    private var borderColor: Color {
        switch draft.status {
        case .pending: .orange.opacity(0.3)
        case .approved: .blue.opacity(0.3)
        case .sent: .green.opacity(0.3)
        case .failed: .red.opacity(0.3)
        }
    }
}
```

- [ ] **Step 3: Create DashboardView**

```swift
// Tempest/PRFeedback/DashboardView.swift
import SwiftUI

struct DashboardView: View {
    let workspace: TempestWorkspace
    @Bindable var draftManager: DraftManager
    let monitor: PRMonitorState?
    let onCheckNow: () -> Void
    let onViewDiff: (String) -> Void   // commit ref
    let onDismissAbandon: (PRDraft) -> Void
    let onApprove: (PRDraft) -> Void

    var body: some View {
        VStack(spacing: 0) {
            DashboardHeaderView(monitor: monitor, onCheckNow: onCheckNow)

            Divider()

            if monitor == nil {
                ContentUnavailableView(
                    "No PR Monitored",
                    systemImage: "eye.slash",
                    description: Text("Open a PR to start monitoring for review comments.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let workspaceDrafts = draftManager.drafts(for: workspace.name)
                if workspaceDrafts.isEmpty {
                    ContentUnavailableView(
                        "No Drafts",
                        systemImage: "tray",
                        description: Text("Waiting for review comments...")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            // Pending drafts first
                            ForEach(pendingIndices, id: \.self) { index in
                                DraftCardView(
                                    draft: $draftManager.drafts[index],
                                    onApprove: { onApprove(draftManager.drafts[index]) },
                                    onDismiss: { onDismissAbandon(draftManager.drafts[index]) },
                                    onViewDiff: {
                                        if let ref = draftManager.drafts[index].commitRef {
                                            onViewDiff(ref)
                                        }
                                    }
                                )
                            }

                            // Sent/failed drafts collapsed
                            ForEach(completedIndices, id: \.self) { index in
                                DraftCardView(
                                    draft: $draftManager.drafts[index],
                                    onApprove: {},
                                    onDismiss: {},
                                    onViewDiff: {}
                                )
                                .opacity(0.7)
                            }
                        }
                        .padding(16)
                    }
                }
            }
        }
    }

    private var pendingIndices: [Int] {
        draftManager.drafts.indices.filter {
            draftManager.drafts[$0].workspaceName == workspace.name &&
            draftManager.drafts[$0].status == .pending
        }
    }

    private var completedIndices: [Int] {
        draftManager.drafts.indices.filter {
            draftManager.drafts[$0].workspaceName == workspace.name &&
            draftManager.drafts[$0].status != .pending
        }
    }
}
```

- [ ] **Step 4: Replace dashboard stub in WorkspaceDetailView**

In `Tempest/Views/WorkspaceDetailView.swift`, replace lines 61-68 (the `ContentUnavailableView` stub) with the new `DashboardView`, passing through the required dependencies from `WorkspaceManager`.

The exact integration depends on how `WorkspaceManager` exposes `draftManager` and `prMonitors` (added in Task 8). For now, wire it up with the placeholder:

```swift
if viewMode == .dashboard {
    DashboardView(
        workspace: workspace,
        draftManager: manager.draftManager,
        monitor: manager.prMonitors[workspace.name],
        onCheckNow: { Task { await manager.pollNow(workspace: workspace.name) } },
        onViewDiff: { ref in
            diffScope = .singleCommit(ref: ref)
            viewMode = .diffView
        },
        onDismissAbandon: { draft in manager.dismissDraft(draft) },
        onApprove: { draft in Task { await manager.approveDraft(draft) } }
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
}
```

- [ ] **Step 5: Build and verify no compilation errors**

Run: `xcodebuild build -scheme Tempest 2>&1 | tail -20`
Expected: Build succeeds (dashboard wiring may need adjustment based on exact WorkspaceManager API — handled in Task 8)

- [ ] **Step 6: Commit**

```bash
jj describe -m "Add Dashboard view with draft cards, header, and approval actions"
jj new
```

---

## Task 8: Wire Everything Together

**Files:**
- Modify: `Tempest/Workspace/WorkspaceManager.swift`
- Modify: `Tempest/Views/WorkspaceDetailView.swift`
- Modify: `Tempest/DiffView/Views/FileTreeView.swift:18-21`

This task connects all the individual components into a working system.

- [ ] **Step 1: Add PR feedback properties to WorkspaceManager**

Add to `WorkspaceManager`:

```swift
// PR Feedback system
let draftManager = DraftManager()
var prMonitors: [String: PRMonitorState] = [:]  // keyed by workspace name
var prPollers: [String: PRPoller] = [:]
private(set) lazy var prSocketServer: PRSocketServer = {
    let server = PRSocketServer()
    server.onDraftReceived = { [weak self] workspace, body in
        guard let self, let monitor = self.prMonitors[workspace] else { return }
        self.draftManager.addDraft(from: body, workspace: workspace, monitor: monitor)
    }
    return server
}()
```

- [ ] **Step 2: Add startPRMonitor and stopPRMonitor methods**

```swift
func startPRMonitor(workspace: TempestWorkspace, repo: String, prNumber: Int, prURL: String, prOwner: String) {
    // Start socket server if not running
    if prMonitors.isEmpty {
        try? prSocketServer.start()
    }

    let monitor = PRMonitorState(
        workspaceName: workspace.name,
        repo: repo,
        prNumber: prNumber,
        prURL: prURL,
        prOwner: prOwner,
        seenCommentIDs: [],
        lastPoll: Date(),
        isActive: true,
        storedComments: [:]
    )
    prMonitors[workspace.name] = monitor

    let poller = PRPoller()
    poller.onNewComments = { [weak self] wsName, comments in
        guard let self, var mon = self.prMonitors[wsName] else { return }
        let newComments = PRPoller.filterNew(comments: comments, seen: mon.seenCommentIDs, prOwner: mon.prOwner)
        for comment in newComments {
            mon.seenCommentIDs.insert(comment.nodeID)
            mon.storedComments[comment.nodeID] = comment.toStoredComment()

            // Send SSE event
            let eventData = try? JSONEncoder().encode(comment)
            if let data = eventData, let json = String(data: data, encoding: .utf8) {
                self.prSocketServer.sendEvent(workspace: wsName, event: "review_comment", data: json)
            }
        }
        mon.lastPoll = Date()
        self.prMonitors[wsName] = mon
    }
    poller.startPolling(monitor: monitor)
    prPollers[workspace.name] = poller
}

func stopPRMonitor(workspace: String) {
    prPollers[workspace]?.stopPolling()
    prPollers.removeValue(forKey: workspace)
    prMonitors.removeValue(forKey: workspace)

    if prMonitors.isEmpty {
        prSocketServer.stop()
    }
}

func pollNow(workspace: String) async {
    guard let monitor = prMonitors[workspace] else { return }
    await prPollers[workspace]?.pollNow(monitor: monitor)
}
```

- [ ] **Step 3: Add approveDraft and dismissDraft methods**

```swift
func approveDraft(_ draft: PRDraft) async {
    guard let index = draftManager.drafts.firstIndex(where: { $0.id == draft.id }) else { return }
    draftManager.drafts[index].status = .approved

    // Push if code change
    if draft.hasCodeChange {
        guard let workspace = workspaces.first(where: { $0.name == draft.workspaceName }),
              let provider = providers[workspace.sourceRepo] else {
            draftManager.drafts[index].status = .failed("Workspace not found")
            return
        }
        do {
            switch provider.vcsType {
            case .jj:
                try await runCommand("jj", args: ["git", "push"], in: workspace.path)
            case .git:
                try await runCommand("git", args: ["push"], in: workspace.path)
            }
        } catch {
            draftManager.drafts[index].status = .failed("Push failed: \(error.localizedDescription)")
            return
        }
    }

    // Post reply to GitHub
    do {
        let ghPath = try pathResolver.resolve(binary: "gh", configuredPath: nil)
        try await runCommand(ghPath, args: [
            "api", "repos/\(draft.repo)/pulls/\(draft.prNumber)/comments",
            "-f", "body=\(draft.replyText)",
            "-F", "in_reply_to=\(draft.commentMetadata.commentID)"
        ], in: URL(fileURLWithPath: NSHomeDirectory()))
        draftManager.drafts[index].status = .sent
    } catch {
        let msg = draft.hasCodeChange
            ? "Reply failed but code was pushed: \(error.localizedDescription)"
            : "Reply failed: \(error.localizedDescription)"
        draftManager.drafts[index].status = .failed(msg)
    }
}

func dismissDraft(_ draft: PRDraft) {
    // For now, simple dismiss. Abandon logic can be added as follow-up
    // since it requires VCS-specific handling and confirmation UI
    draftManager.dismiss(draftID: draft.id)
}

private func runCommand(_ binary: String, args: [String], in directory: URL) async throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: binary)
    process.arguments = args
    process.currentDirectoryURL = directory
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        let stderr = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        throw TempestError.commandFailed("\(binary) \(args.joined(separator: " ")): \(stderr)")
    }
    return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
}
```

- [ ] **Step 4: Add singleCommit drafts to FileTreeView scope picker**

In `Tempest/DiffView/Views/FileTreeView.swift`, after the existing scope buttons (line 20-21), add draft scope buttons:

```swift
HStack(spacing: 4) {
    scopeButton(label: "Current Change", scope: .currentChange)
    scopeButton(label: "Since Trunk", scope: .sinceTrunk)
    // Draft commit scopes will be injected from parent via a new property
}
```

Add a new property to `FileTreeView`:

```swift
var draftScopes: [(label: String, scope: DiffScope)] = []
```

And render them:

```swift
ForEach(draftScopes, id: \.label) { item in
    scopeButton(label: item.label, scope: item.scope)
}
```

- [ ] **Step 5: Build the full project**

Run: `xcodebuild build -scheme Tempest 2>&1 | tail -20`
Expected: Build succeeds

- [ ] **Step 6: Commit**

```bash
jj describe -m "Wire PR feedback system into WorkspaceManager and views"
jj new
```

---

## Task 9: Dismiss with Abandon

**Files:**
- Modify: `Tempest/Workspace/WorkspaceManager.swift`
- Modify: `Tempest/PRFeedback/DashboardView.swift`

- [ ] **Step 1: Add dismiss confirmation with abandon option**

Update `DashboardView` to show a confirmation alert when Dismiss is clicked:

```swift
@State private var draftToDismiss: PRDraft?
@State private var showDismissConfirmation = false

// In the DraftCardView's onDismiss:
onDismiss: {
    draftToDismiss = draftManager.drafts[index]
    showDismissConfirmation = true
}

// Add alert:
.alert("Dismiss Draft", isPresented: $showDismissConfirmation) {
    Button("Dismiss & Abandon", role: .destructive) {
        if let draft = draftToDismiss {
            Task { await onDismissAbandon(draft, abandon: true) }
        }
    }
    Button("Dismiss & Keep") {
        if let draft = draftToDismiss {
            Task { await onDismissAbandon(draft, abandon: false) }
        }
    }
    Button("Cancel", role: .cancel) {}
} message: {
    Text("Remove this draft? 'Abandon' will also remove the commit from the repository.")
}
```

- [ ] **Step 2: Implement abandon in WorkspaceManager**

```swift
func dismissDraft(_ draft: PRDraft, abandon: Bool) async {
    draftManager.dismiss(draftID: draft.id)

    guard abandon, draft.hasCodeChange, let ref = draft.commitRef else { return }

    guard let workspace = workspaces.first(where: { $0.name == draft.workspaceName }),
          let provider = providers[workspace.sourceRepo] else { return }

    switch provider.vcsType {
    case .jj:
        try? await runCommand("jj", args: ["abandon", ref], in: workspace.path)
    case .git:
        // Check if this is the latest commit
        let head = (try? await runCommand("git", args: ["rev-parse", "HEAD"], in: workspace.path))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if head == ref {
            try? await runCommand("git", args: ["reset", "--hard", "\(ref)~1"], in: workspace.path)
        } else {
            // Not the latest commit — can't auto-abandon safely.
            // Open a shell tab with rebase -i so the user can remove it.
            // Find the workspace's pane and open a shell tab with the command.
            // For now, surface a message via a notification or alert.
            // The dashboard should show this as a note on the dismissed draft.
            // Implementation: post a notification that WorkspaceDetailView
            // observes to show an alert with the manual instructions:
            //   "Commit \(ref.prefix(7)) is not the latest commit.
            //    Open a shell and run: git rebase -i \(ref)~1
            //    Then delete the line for that commit."
            NotificationCenter.default.post(
                name: .prFeedbackManualAbandonNeeded,
                object: nil,
                userInfo: ["commitRef": ref, "workspaceName": draft.workspaceName]
            )
        }
    }
}
```

- [ ] **Step 3: Build and verify**

Run: `xcodebuild build -scheme Tempest 2>&1 | tail -20`
Expected: Build succeeds

- [ ] **Step 4: Commit**

```bash
jj describe -m "Add dismiss with abandon support for PR drafts"
jj new
```

---

## Task 10: Regenerate Xcode Project

**Files:**
- Modify: `project.yml` (already modified in Task 3)

- [ ] **Step 1: Regenerate the Xcode project**

Run: `xcodegen generate`
Expected: `Tempest.xcodeproj` regenerated with new source files

- [ ] **Step 2: Full build**

Run: `xcodebuild build -scheme Tempest 2>&1 | tail -30`
Expected: Build succeeds

- [ ] **Step 3: Run all tests**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests 2>&1 | tail -30`
Expected: All tests pass

- [ ] **Step 4: Final commit**

```bash
jj describe -m "Regenerate Xcode project and verify full build"
jj new
```
