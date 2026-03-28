import SwiftUI

struct SidebarView: View {
    @Bindable var manager: WorkspaceManager
    @State private var selectedRepoForNewWorkspace: SourceRepo?
    @State private var selectedRepoForSettings: SourceRepo?

    var body: some View {
        List(selection: $manager.selectedWorkspaceID) {
            ForEach(Array(manager.repos.enumerated()), id: \.element.id) { index, _ in
                let repo = manager.repos[index]

                Section {
                    if repo.isExpanded {
                        NewWorkspaceRow(
                            repo: repo,
                            onNewWorkspace: { selectedRepoForNewWorkspace = repo },
                            onRefresh: { refreshWorkspaces(for: repo) },
                            onRemoveRepo: { manager.removeRepo(repo) }
                        )

                        ForEach(manager.workspaces(for: repo)) { workspace in
                            RichWorkspaceRow(
                                workspace: workspace,
                                sidebarInfo: manager.sidebarInfo[workspace.id],
                                shortcutIndex: manager.keyboardShortcutIndex(for: workspace),
                                onRefreshDiffStats: {
                                    Task { await manager.refreshSidebarInfo(for: workspace) }
                                }
                            )
                            .tag(workspace.id)
                            .accessibilityIdentifier("workspace-row-\(workspace.name)")
                            .contextMenu {
                                Button("Archive Workspace", role: .destructive) {
                                    archiveWorkspace(workspace)
                                }
                            }
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 0) {
                        if index > 0 {
                            Divider()
                                .padding(.bottom, 8)
                        }
                        RepoHeaderRow(repo: repo) {
                            manager.repos[index].isExpanded.toggle()
                        } onSettings: {
                            selectedRepoForSettings = repo
                        }
                    }
                    .contextMenu {
                        Button("New Workspace...") {
                            selectedRepoForNewWorkspace = repo
                        }

                        Divider()

                        Button("Refresh Workspaces") {
                            refreshWorkspaces(for: repo)
                        }

                        Button("Open in Finder") {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: repo.path.path)
                        }

                        Button("Copy Path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(repo.path.path, forType: .string)
                        }

                        Divider()

                        Button("Remove Repository", role: .destructive) {
                            manager.removeRepo(repo)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityIdentifier("sidebar")
        .alert("Error", isPresented: Binding(
            get: { manager.errorMessage != nil },
            set: { if !$0 { manager.errorMessage = nil } }
        )) {
            Button("OK") { manager.errorMessage = nil }
        } message: {
            Text(manager.errorMessage ?? "")
        }
        .safeAreaInset(edge: .bottom) {
            SidebarToolbar {
                NotificationCenter.default.post(name: .openRepositoryRequested, object: nil)
            }
        }
        .sheet(item: $selectedRepoForNewWorkspace) { repo in
            NewWorkspaceSheet(repo: repo, manager: manager) {
                selectedRepoForNewWorkspace = nil
            }
        }
        .sheet(item: $selectedRepoForSettings) { repo in
            RepoSettingsSheet(repo: repo, manager: manager) {
                selectedRepoForSettings = nil
            }
        }
        .task {
            manager.startSidebarRefresh()
        }
    }

    private func archiveWorkspace(_ workspace: TempestWorkspace) {
        Task {
            do {
                try await manager.archiveWorkspace(workspace)
            } catch {
                manager.errorMessage = error.localizedDescription
            }
        }
    }

    private func refreshWorkspaces(for repo: SourceRepo) {
        Task {
            do {
                try await manager.refreshWorkspaces(for: repo)
            } catch {
                manager.errorMessage = error.localizedDescription
            }
        }
    }
}
