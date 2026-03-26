import Foundation
import SwiftUI

@MainActor @Observable
final class WorkspaceManager {
    var repos: [SourceRepo] = []
    var workspaces: [TempestWorkspace] = []
    var selectedWorkspaceID: UUID?
    var errorMessage: String?
    var sidebarInfo: [UUID: WorkspaceSidebarInfo] = [:]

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
