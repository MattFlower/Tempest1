import Foundation
import SwiftUI

@MainActor @Observable
final class WorkspaceManager {
    var repos: [SourceRepo] = []
    var workspaces: [TempestWorkspace] = []
    var selectedWorkspaceID: UUID?
    var errorMessage: String?
    var sidebarInfo: [UUID: WorkspaceSidebarInfo] = [:]
    var repoSettings: [String: RepoSettings] = [:]

    private var providers: [URL: VCSProvider] = [:]
    private var sidebarRefreshTask: Task<Void, Never>?
    var config: AppConfig

    /// Per-workspace pane tree, keyed by workspace path string.
    /// Updated by WorkspaceDetailView when pane structure changes.
    var paneStates: [String: PaneNode] = [:]

    /// Pane recipes for workspaces that need a custom initial layout.
    /// Keyed by workspace path string. Consumed (removed) by WorkspaceDetailView on appear.
    var paneRecipes: [String: PaneRecipe] = [:]

    /// Saved state loaded at startup, consumed by WorkspaceDetailViews on appear.
    var savedSessionState: SessionState?

    /// Per-workspace PR state, keyed by workspace path string.
    /// Tracks bookmark name (jj) and PR URL after first Open PR.
    var prStates: [String: OpenPRState] = [:]

    /// Per-repo bookmark managers, keyed by source repo URL.
    /// Multiple workspaces from the same repo share one manager.
    private var bookmarkManagers: [URL: BookmarkManager] = [:]

    // MARK: - PR Feedback

    let draftManager = DraftManager()
    var prMonitors: [String: PRMonitorState] = [:]  // keyed by workspace name
    var prPollers: [String: PRPoller] = [:]
    let commentQueue = PRCommentQueue()
    private let prSocketServer = PRSocketServer()

    func bookmarkManager(for workspace: TempestWorkspace) -> BookmarkManager {
        let repoURL = workspace.sourceRepo.standardizedFileURL
        if let existing = bookmarkManagers[repoURL] {
            return existing
        }
        let manager = BookmarkManager(repoPath: repoURL)
        bookmarkManagers[repoURL] = manager
        return manager
    }

    init(config: AppConfig = AppConfig()) {
        self.config = config
        commentQueue.sendEvent = { [weak self] workspace, event, data in
            self?.prSocketServer.sendEvent(workspace: workspace, event: event, data: data)
        }
        prSocketServer.onDraftReceived = { [weak self] workspace, body in
            guard let self, let monitor = self.prMonitors[workspace] else { return }
            self.draftManager.addDraft(from: body, workspace: workspace, monitor: monitor)
            self.commentQueue.draftReceived(workspace: workspace, nodeID: body.nodeID)
        }
    }

    // MARK: - Session State Restore

    /// Load and apply saved session state.
    func loadSessionState(from stateManager: SessionStateManager) {
        savedSessionState = stateManager.load()
        if let savedPath = savedSessionState?.selectedWorkspacePath {
            if let ws = workspaces.first(where: { $0.path.path == savedPath }) {
                selectedWorkspaceID = ws.id
            }
        }
    }

    // MARK: - Repo Management

    func addRepo(at path: URL) async throws {
        let standardized = path.standardizedFileURL
        guard !repos.contains(where: { $0.path.standardizedFileURL == standardized }) else {
            return
        }
        let provider = try VCSDetector.detect(for: path, config: self.config)
        let repo = SourceRepo(path: path)
        repos.append(repo)
        providers[path] = provider

        try await refreshWorkspaces(for: repo)

        saveRepoList()
    }

    func addRepoIfExists(atPath path: String) async {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? await addRepo(at: url)
    }

    func removeRepo(_ repo: SourceRepo) {
        repos.removeAll { $0.id == repo.id }
        workspaces.removeAll { $0.sourceRepo == repo.path }
        providers.removeValue(forKey: repo.path)
        saveRepoList()
    }

    // MARK: - Workspace Management

    func createWorkspace(name: String, for repo: SourceRepo, branch: String? = nil, useExistingBranch: Bool = false) async throws {
        guard let provider = providers[repo.path] else { return }

        let wsRoot = URL(fileURLWithPath: config.workspaceRoot)
            .appendingPathComponent(repo.slug)
            .appendingPathComponent(name)

        let parentDir = wsRoot.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let workspace = try await provider.createWorkspace(name: name, at: wsRoot, branch: branch, useExistingBranch: useExistingBranch)
        workspaces.append(workspace)

        if let script = repoSettings[repo.path.path]?.prepareScript, !script.isEmpty {
            let result = await runPrepareScript(script: script, in: wsRoot)
            if result.exitCode != 0 {
                errorMessage = "Prepare script failed (exit \(result.exitCode)):\n\(result.output)"
            }
        }
    }

    func archiveWorkspace(_ workspace: TempestWorkspace) async throws {
        guard let provider = providers[workspace.sourceRepo] else { return }
        try await provider.archiveWorkspace(workspace)
        workspaces.removeAll { $0.id == workspace.id }
    }

    func refreshWorkspaces(for repo: SourceRepo) async throws {
        guard let provider = providers[repo.path] else { return }
        let wsNames = try await provider.listWorkspaceNames()

        workspaces.removeAll { $0.sourceRepo == repo.path }

        let wsRoot = URL(fileURLWithPath: config.workspaceRoot)
            .appendingPathComponent(repo.slug)

        for name in wsNames {
            if name == "default" {
                let ws = TempestWorkspace(name: name, path: repo.path, sourceRepo: repo.path)
                workspaces.append(ws)
                continue
            }

            let expectedPath = wsRoot.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: expectedPath.path) {
                let ws = TempestWorkspace(name: name, path: expectedPath, sourceRepo: repo.path)
                workspaces.append(ws)
            }
        }
    }

    // MARK: - Workspace helpers

    func workspaces(for repo: SourceRepo) -> [TempestWorkspace] {
        workspaces.filter { $0.sourceRepo == repo.path }
    }

    var selectedWorkspace: TempestWorkspace? {
        guard let id = selectedWorkspaceID else { return nil }
        return workspaces.first { $0.id == id }
    }

    func vcsType(for repo: SourceRepo) -> VCSType? {
        providers[repo.path]?.vcsType
    }

    func vcsProvider(for workspace: TempestWorkspace) -> VCSProvider? {
        providers[workspace.sourceRepo]
    }

    // MARK: - Sidebar Info

    private var previousStatuses: [UUID: WorkspaceStatus] = [:]

    private static var sidebarCacheURL: URL {
        AppConfig.configDirURL.appendingPathComponent("sidebar-cache.json")
    }

    func refreshSidebarInfo(for workspace: TempestWorkspace) async {
        guard let provider = providers[workspace.sourceRepo] else { return }
        do {
            let bookmark = try await provider.bookmarkName(for: workspace)
            let stats = try await provider.diffStats(for: workspace)
            let info = WorkspaceSidebarInfo(
                bookmarkName: bookmark,
                diffStats: stats,
                fetchedAt: Date()
            )
            sidebarInfo[workspace.id] = info
            saveSidebarCacheEntry(info, forPath: workspace.path.path)
        } catch {
            // Keep existing cached data on error, only update fetchedAt
            if var existing = sidebarInfo[workspace.id] {
                existing.fetchedAt = Date()
                sidebarInfo[workspace.id] = existing
            }
        }
    }

    func startSidebarRefresh() {
        sidebarRefreshTask?.cancel()

        sidebarRefreshTask = Task {
            // Initial full refresh
            for workspace in workspaces {
                await refreshSidebarInfo(for: workspace)
            }

            // Smart polling loop
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))

                for workspace in workspaces {
                    let prevStatus = previousStatuses[workspace.id]
                    let wasWorking = prevStatus == .working || prevStatus == .needsInput
                    let isNowIdle = workspace.status != .working && workspace.status != .needsInput

                    let secondsSinceRefresh: Double
                    if let info = sidebarInfo[workspace.id] {
                        secondsSinceRefresh = -info.fetchedAt.timeIntervalSinceNow
                    } else {
                        secondsSinceRefresh = .infinity
                    }

                    let shouldRefresh: Bool
                    if wasWorking && isNowIdle {
                        shouldRefresh = true
                    } else if workspace.status == .working || workspace.status == .needsInput {
                        shouldRefresh = secondsSinceRefresh >= 60
                    } else {
                        shouldRefresh = secondsSinceRefresh >= 600
                    }

                    previousStatuses[workspace.id] = workspace.status

                    if shouldRefresh {
                        await refreshSidebarInfo(for: workspace)
                    }
                }
            }
        }
    }

    func keyboardShortcutIndex(for workspace: TempestWorkspace) -> Int? {
        guard let index = workspaces.firstIndex(where: { $0.id == workspace.id }) else { return nil }
        let oneBasedIndex = index + 1
        return oneBasedIndex <= 9 ? oneBasedIndex : nil
    }

    // MARK: - Sidebar Cache Persistence

    func loadSidebarCache() {
        let url = Self.sidebarCacheURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode([String: WorkspaceSidebarInfo].self, from: data)
        else { return }

        for workspace in workspaces {
            if let cached = cache[workspace.path.path] {
                sidebarInfo[workspace.id] = cached
            }
        }
    }

    private func saveSidebarCacheEntry(_ info: WorkspaceSidebarInfo, forPath path: String) {
        let url = Self.sidebarCacheURL
        var cache: [String: WorkspaceSidebarInfo] = [:]

        if let data = try? Data(contentsOf: url),
           let existing = try? JSONDecoder().decode([String: WorkspaceSidebarInfo].self, from: data) {
            cache = existing
        }

        cache[path] = info

        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        if let data = try? encoder.encode(cache) {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - PR Feedback Methods

    func startPRMonitor(workspace: TempestWorkspace, repo: String, prNumber: Int, prURL: String, prOwner: String) {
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
            }
            mon.lastPoll = Date()
            self.prMonitors[wsName] = mon

            // Enqueue new comments — they'll be sent one at a time
            if !newComments.isEmpty {
                self.commentQueue.enqueue(comments: newComments, workspace: wsName)
            }
        }
        poller.startPolling(monitor: monitor)
        prPollers[workspace.name] = poller
    }

    func stopPRMonitor(workspace: String) {
        prPollers[workspace]?.stopPolling()
        prPollers.removeValue(forKey: workspace)
        prMonitors.removeValue(forKey: workspace)
        commentQueue.clear(workspace: workspace)
        if prMonitors.isEmpty {
            prSocketServer.stop()
        }
    }

    func pollNow(workspace: String) async {
        guard let monitor = prMonitors[workspace] else { return }
        await prPollers[workspace]?.pollNow(monitor: monitor)
    }

    func approveDraft(_ draft: PRDraft) async {
        guard let index = draftManager.drafts.firstIndex(where: { $0.id == draft.id }) else { return }
        draftManager.drafts[index].status = .approved

        if draft.hasCodeChange {
            guard let workspace = workspaces.first(where: { $0.name == draft.workspaceName }),
                  let provider = providers[workspace.sourceRepo] else {
                draftManager.drafts[index].status = .failed("Workspace not found")
                return
            }
            do {
                let pathResolver = PathResolver()
                switch provider.vcsType {
                case .jj:
                    let jjPath = try pathResolver.resolve(binary: "jj", configuredPath: config.jjPath)
                    _ = try await runExternalCommand(jjPath, args: ["git", "push"], in: workspace.path)
                case .git:
                    let gitPath = try pathResolver.resolve(binary: "git", configuredPath: config.gitPath)
                    _ = try await runExternalCommand(gitPath, args: ["push"], in: workspace.path)
                }
            } catch {
                draftManager.drafts[index].status = .failed("Push failed: \(error.localizedDescription)")
                return
            }
        }

        do {
            let pathResolver = PathResolver()
            let ghPath = try pathResolver.resolve(binary: "gh", configuredPath: nil)
            _ = try await runExternalCommand(ghPath, args: [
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

    func dismissDraft(_ draft: PRDraft, abandon: Bool = true) async {
        draftManager.dismiss(draftID: draft.id)

        guard abandon, draft.hasCodeChange, let ref = draft.commitRef else { return }

        guard let workspace = workspaces.first(where: { $0.name == draft.workspaceName }),
              let provider = providers[workspace.sourceRepo] else { return }

        let pathResolver = PathResolver()
        switch provider.vcsType {
        case .jj:
            guard let jjPath = try? pathResolver.resolve(binary: "jj", configuredPath: config.jjPath) else { return }
            try? await runExternalCommand(jjPath, args: ["abandon", ref], in: workspace.path)
        case .git:
            guard let gitPath = try? pathResolver.resolve(binary: "git", configuredPath: config.gitPath) else { return }
            let head = (try? await runExternalCommand(gitPath, args: ["rev-parse", "HEAD"], in: workspace.path))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if head == ref {
                try? await runExternalCommand(gitPath, args: ["reset", "--hard", "\(ref)~1"], in: workspace.path)
            } else {
                NotificationCenter.default.post(
                    name: .prFeedbackManualAbandonNeeded,
                    object: nil,
                    userInfo: ["commitRef": ref, "workspaceName": draft.workspaceName]
                )
            }
        }
    }

    @discardableResult
    private func runExternalCommand(_ binary: String, args: [String], in directory: URL) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        process.currentDirectoryURL = directory
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let stderr = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw TempestError.commandFailed(command: binary, exitCode: process.terminationStatus, stderr: stderr)
        }
        return String(data: stdoutPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    // MARK: - Repo Settings

    func loadRepoSettings() {
        repoSettings = RepoSettings.loadAll(from: RepoSettings.fileURL)
    }

    func updateRepoSettings(for repo: SourceRepo, _ settings: RepoSettings) {
        repoSettings[repo.path.path] = settings
        RepoSettings.saveAll(repoSettings, to: RepoSettings.fileURL)
    }

    nonisolated func runPrepareScript(script: String, in directory: URL) async -> (exitCode: Int32, output: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-l", "-c", script]
                process.currentDirectoryURL = directory

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe

                do {
                    try process.run()
                    process.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let output = String(data: data, encoding: .utf8) ?? ""
                    continuation.resume(returning: (process.terminationStatus, output))
                } catch {
                    continuation.resume(returning: (1, error.localizedDescription))
                }
            }
        }
    }

    // MARK: - Persistence

    func loadRepos() async {
        do {
            let paths = try AppConfig.loadRepoPaths(from: AppConfig.reposFileURL)
            for pathStr in paths {
                let url = URL(fileURLWithPath: pathStr)
                try? await addRepo(at: url)
            }
        } catch {
            // First launch or corrupt file — start fresh
        }
    }

    func loadConfig() {
        do {
            config = try AppConfig.load(from: AppConfig.configFileURL)
        } catch {
            config = AppConfig()
        }
    }

    private func saveRepoList() {
        let paths = repos.map { $0.path.path }
        try? AppConfig.saveRepoPaths(paths, to: AppConfig.reposFileURL)
    }
}

extension Notification.Name {
    static let prFeedbackManualAbandonNeeded = Notification.Name("prFeedbackManualAbandonNeeded")
}
