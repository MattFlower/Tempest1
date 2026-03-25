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
    case historyViewer
    case browser
    case markdownViewer
    case editor
}

struct HistoryViewerTabState: Codable {
    let selectedSessionId: String?
    let searchQuery: String?
    let searchScope: String?
}

struct MarkdownViewerTabState: Codable {
    let filePath: String
}

struct PaneTabState: Codable {
    let kind: PaneTabKindState
    let label: String
    let sessionID: String?
    let historyViewerState: HistoryViewerTabState?
    let browserURL: String?
    let markdownViewerState: MarkdownViewerTabState?
    let editorFilePath: String?

    init(kind: PaneTabKindState, label: String, sessionID: String?,
         historyViewerState: HistoryViewerTabState? = nil,
         browserURL: String? = nil,
         markdownViewerState: MarkdownViewerTabState? = nil,
         editorFilePath: String? = nil) {
        self.kind = kind
        self.label = label
        self.sessionID = sessionID
        self.historyViewerState = historyViewerState
        self.browserURL = browserURL
        self.markdownViewerState = markdownViewerState
        self.editorFilePath = editorFilePath
    }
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

// MARK: - SessionStateManager

@MainActor @Observable
final class SessionStateManager {
    private let directory: URL
    private let stateFileName = "session-state.json"
    private static let currentVersion = 1

    private var stateFileURL: URL {
        directory.appendingPathComponent(stateFileName)
    }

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

// MARK: - Snapshot: PaneNode → PaneNodeState

extension SessionStateManager {
    /// Convert an in-memory PaneNode tree into a serializable PaneNodeState.
    /// Looks up Claude session IDs from PID files at snapshot time.
    /// Must run on MainActor because PaneNode contains TerminalViewState (not Sendable).
    static func snapshot(node: PaneNode, workspacePath: String, claudeDir: URL? = nil) -> PaneNodeState {
        switch node {
        case .leaf(let pane):
            let tabStates = pane.tabs.map { tab -> PaneTabState in
                let kind: PaneTabKindState
                switch tab.kind {
                case .claude: kind = .claude
                case .shell: kind = .shell
                case .historyViewer: kind = .historyViewer
                case .browser: kind = .browser
                case .markdownViewer: kind = .markdownViewer
                case .editor: kind = .editor
                }

                if tab.kind == .historyViewer {
                    return PaneTabState(kind: kind, label: tab.label, sessionID: nil)
                }

                if tab.kind == .browser {
                    return PaneTabState(kind: kind, label: tab.label, sessionID: nil,
                                        browserURL: tab.browserState?.currentURL)
                }

                if tab.kind == .markdownViewer {
                    return PaneTabState(
                        kind: kind,
                        label: tab.label,
                        sessionID: nil,
                        markdownViewerState: tab.markdownFilePath.map { MarkdownViewerTabState(filePath: $0) }
                    )
                }

                if tab.kind == .editor {
                    return PaneTabState(
                        kind: kind,
                        label: tab.label,
                        sessionID: nil,
                        editorFilePath: tab.markdownFilePath
                    )
                }

                var sessionID: String? = nil
                if tab.kind == .claude, tab.isAlive {
                    if let pid = tab.processID {
                        sessionID = lookupSessionID(forPID: pid, claudeDir: claudeDir)
                    }
                    // Fallback: if no PID or PID lookup failed, try cwd-based matching
                    if sessionID == nil {
                        let matches = findSessionIDs(forWorkspacePath: workspacePath, claudeDir: claudeDir)
                        sessionID = matches.first
                    }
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

// MARK: - PID → Session ID Lookup

extension SessionStateManager {
    /// Claude Code PID file structure
    private struct ClaudeSessionFile: Codable {
        let pid: Int
        let sessionId: String
        let cwd: String
        let startedAt: Int64
    }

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
