import SwiftUI

struct SidebarView: View {
    @Bindable var manager: WorkspaceManager
    @State private var selectedRepoForNewWorkspace: SourceRepo?

    var body: some View {
        List(selection: $manager.selectedWorkspaceID) {
            ForEach(manager.repos) { repo in
                Section {
                    ForEach(manager.workspaces(for: repo)) { workspace in
                        WorkspaceRow(workspace: workspace)
                            .tag(workspace.id)
                            .accessibilityIdentifier("workspace-row-\(workspace.name)")
                            .contextMenu {
                                Button("Archive Workspace", role: .destructive) {
                                    archiveWorkspace(workspace)
                                }
                            }
                    }
                } header: {
                    HStack {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(repo.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                    }
                    .contextMenu {
                        Button("New Workspace...") {
                            selectedRepoForNewWorkspace = repo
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
        .navigationTitle("Tempest")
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
            HStack {
                Button {
                    selectedRepoForNewWorkspace = manager.repos.first
                } label: {
                    Label("New Workspace", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .disabled(manager.repos.isEmpty)
                .help("New Workspace")
                .accessibilityIdentifier("new-workspace-button")

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
        .sheet(item: $selectedRepoForNewWorkspace) { repo in
            NewWorkspaceSheet(repo: repo, manager: manager) {
                selectedRepoForNewWorkspace = nil
            }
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
}

struct WorkspaceRow: View {
    let workspace: TempestWorkspace

    var body: some View {
        HStack {
            Image(systemName: "diamond")
                .foregroundStyle(.secondary)
                .font(.caption)
            Text(workspace.name)
            Spacer()
            StatusDot(status: workspace.status)
        }
    }
}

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
