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

    // MARK: - PID to Session ID Lookup

    func testLookupSessionIDFromPIDFile() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        let sessionsDir = tempDir.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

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

    func testFindSessionIDsByWorkspacePath() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        let sessionsDir = tempDir.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pid1Data = """
        {"pid": 111, "sessionId": "session-aaa", "cwd": "/Users/test/repo", "startedAt": 100}
        """.data(using: .utf8)!
        try pid1Data.write(to: sessionsDir.appendingPathComponent("111.json"))

        let pid2Data = """
        {"pid": 222, "sessionId": "session-bbb", "cwd": "/Users/test/repo", "startedAt": 200}
        """.data(using: .utf8)!
        try pid2Data.write(to: sessionsDir.appendingPathComponent("222.json"))

        let pid3Data = """
        {"pid": 333, "sessionId": "session-ccc", "cwd": "/Users/test/other", "startedAt": 300}
        """.data(using: .utf8)!
        try pid3Data.write(to: sessionsDir.appendingPathComponent("333.json"))

        let results = SessionStateManager.findSessionIDs(forWorkspacePath: "/Users/test/repo", claudeDir: tempDir)
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results.contains("session-aaa"))
        XCTAssertTrue(results.contains("session-bbb"))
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

    // MARK: - E2E Round-Trip Tests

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

    func testMarkdownViewerTabStatePersistence() throws {
        let tab = PaneTabState(
            kind: .markdownViewer,
            label: "README.md",
            sessionID: nil,
            markdownViewerState: MarkdownViewerTabState(filePath: "/Users/test/repo/README.md")
        )
        let data = try JSONEncoder().encode(tab)
        let decoded = try JSONDecoder().decode(PaneTabState.self, from: data)
        XCTAssertEqual(decoded.kind, .markdownViewer)
        XCTAssertEqual(decoded.markdownViewerState?.filePath, "/Users/test/repo/README.md")
    }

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

    func testEditorTabStatePersistence() throws {
        let tab = PaneTabState(
            kind: .editor,
            label: "main.swift",
            sessionID: nil,
            editorFilePath: "/Users/test/repo/main.swift"
        )
        let data = try JSONEncoder().encode(tab)
        let decoded = try JSONDecoder().decode(PaneTabState.self, from: data)
        XCTAssertEqual(decoded.kind, .editor)
        XCTAssertEqual(decoded.editorFilePath, "/Users/test/repo/main.swift")
    }

    func testHistoryViewerTabRoundTrip() throws {
        let tab = PaneTabState(
            kind: .historyViewer,
            label: "Chat History",
            sessionID: nil,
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

    func testSnapshotEditorTab() {
        let tab = PaneTab(terminalState: nil, kind: .editor, label: "main.swift", markdownFilePath: "/tmp/main.swift")
        let pane = Pane(tabs: [tab], selectedTabID: tab.id)
        let node = PaneNode.leaf(pane)

        let snapshot = SessionStateManager.snapshot(node: node, workspacePath: "/tmp")

        if case .leaf(let paneState) = snapshot {
            XCTAssertEqual(paneState.tabs.count, 1)
            XCTAssertEqual(paneState.tabs[0].kind, .editor)
            XCTAssertEqual(paneState.tabs[0].editorFilePath, "/tmp/main.swift")
        } else {
            XCTFail("Expected leaf")
        }
    }

    func testSnapshotThenSaveLoadRoundTrip() throws {
        // Build in-memory PaneNode tree
        let tab1 = PaneTab(terminalState: nil, kind: .claude, label: "Claude 1", processID: nil)
        let tab2 = PaneTab(terminalState: nil, kind: .shell, label: "Shell")
        let pane1 = Pane(tabs: [tab1, tab2], selectedTabID: tab1.id)

        let tab3 = PaneTab(terminalState: nil, kind: .claude, label: "Claude 2", processID: nil)
        let pane2 = Pane(tabs: [tab3], selectedTabID: tab3.id)

        let node = PaneNode.split(
            id: UUID(),
            children: [.leaf(pane1), .leaf(pane2)],
            ratios: [0.5, 0.5]
        )

        // Snapshot
        let snapshot = SessionStateManager.snapshot(node: node, workspacePath: "/tmp/test")

        // Save
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = SessionStateManager(directory: tempDir)
        let state = SessionState(
            version: 1,
            savedAt: Date(),
            selectedWorkspacePath: "/tmp/test",
            workspaces: ["/tmp/test": WorkspacePaneState(workspacePath: "/tmp/test", paneTree: snapshot)]
        )
        try manager.save(state)

        // Load and verify
        let loaded = manager.load()
        XCTAssertNotNil(loaded)
        let loadedWps = loaded?.workspaces["/tmp/test"]
        if case .split(let children, _) = loadedWps?.paneTree {
            XCTAssertEqual(children.count, 2)
            if case .leaf(let p1) = children[0] {
                XCTAssertEqual(p1.tabs.count, 2)
                XCTAssertEqual(p1.tabs[0].kind, .claude)
                XCTAssertEqual(p1.tabs[1].kind, .shell)
                XCTAssertEqual(p1.selectedTabIndex, 0)
            } else {
                XCTFail("Expected leaf")
            }
        } else {
            XCTFail("Expected split")
        }
    }
}
