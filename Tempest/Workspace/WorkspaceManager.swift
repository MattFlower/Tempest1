import Foundation
import SwiftUI

@MainActor @Observable
final class WorkspaceManager {
    var repos: [SourceRepo] = []
    var workspaces: [TempestWorkspace] = []
    var selectedWorkspaceID: UUID?
    var errorMessage: String?

    private var providers: [URL: VCSProvider] = [:]
    var config: AppConfig

    /// Per-workspace pane tree, keyed by workspace path string.
    /// Updated by WorkspaceDetailView when pane structure changes.
    var paneStates: [String: PaneNode] = [:]

    /// Pane recipes for workspaces that need a custom initial layout.
    /// Keyed by workspace path string. Consumed (removed) by WorkspaceDetailView on appear.
    var paneRecipes: [String: PaneRecipe] = [:]

    /// Saved state loaded at startup, consumed by WorkspaceDetailViews on appear.
    var savedSessionState: SessionState?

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
