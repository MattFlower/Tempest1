import SwiftUI
import GhosttyTerminal

struct WorkspaceDetailView: View {
    let workspace: TempestWorkspace
    @Bindable var manager: WorkspaceManager
    @State private var terminalState: TerminalViewState?
    @State private var sessionManager: SessionManager?
    @State private var errorMessage: String?
    @State private var showArchiveConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            if let error = errorMessage {
                ErrorBanner(message: error) {
                    errorMessage = nil
                }
            }

            WorkspaceToolbar(
                workspace: workspace,
                onNewSession: { startNewSession() },
                onResumeSession: { startResumeSession() },
                onArchive: { showArchiveConfirmation = true }
            )
            .confirmationDialog(
                "Archive '\(workspace.name)'?",
                isPresented: $showArchiveConfirmation,
                titleVisibility: .visible
            ) {
                Button("Archive", role: .destructive) { archiveWorkspace() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This will delete the workspace directory. Branch history is preserved in the repository.")
            }

            if let state = terminalState {
                TempestTerminalView(terminalState: state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "No Active Session",
                    systemImage: "terminal",
                    description: Text("Start a new session or resume a previous one.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            sessionManager = SessionManager(config: manager.config)
        }
    }

    private func startNewSession() {
        guard let sm = sessionManager else { return }
        do {
            let state = try sm.createNewSession(in: workspace.path)
            state.onClose = { _ in
                updateWorkspaceStatus(.exited)
            }
            terminalState = state
            updateWorkspaceStatus(.running)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startResumeSession() {
        guard let sm = sessionManager else { return }
        do {
            let state = try sm.createResumeSession(in: workspace.path)
            state.onClose = { _ in
                updateWorkspaceStatus(.exited)
            }
            terminalState = state
            updateWorkspaceStatus(.running)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func archiveWorkspace() {
        Task {
            do {
                try await manager.archiveWorkspace(workspace)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func updateWorkspaceStatus(_ status: WorkspaceStatus) {
        if let idx = manager.workspaces.firstIndex(where: { $0.id == workspace.id }) {
            manager.workspaces[idx].status = status
        }
    }
}

struct WorkspaceToolbar: View {
    let workspace: TempestWorkspace
    let onNewSession: () -> Void
    let onResumeSession: () -> Void
    let onArchive: () -> Void

    var body: some View {
        HStack {
            Text(workspace.name)
                .font(.headline)
                .accessibilityIdentifier("workspace-title")

            StatusBadge(status: workspace.status)

            Spacer()

            Button("New Session") { onNewSession() }
                .keyboardShortcut("t")
                .accessibilityIdentifier("new-session-button")

            Button("Resume") { onResumeSession() }
                .accessibilityIdentifier("resume-session-button")

            Button(role: .destructive) { onArchive() } label: {
                Image(systemName: "archivebox")
            }
            .keyboardShortcut(.delete)
            .help("Archive Workspace")
            .accessibilityIdentifier("archive-workspace-button")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct StatusBadge: View {
    let status: WorkspaceStatus

    var body: some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
            .accessibilityIdentifier("workspace-status-badge")
    }

    private var label: String {
        switch status {
        case .idle: return "IDLE"
        case .running: return "RUNNING"
        case .exited: return "EXITED"
        case .error: return "ERROR"
        }
    }

    private var color: Color {
        switch status {
        case .idle: return .gray
        case .running: return .green
        case .exited: return .yellow
        case .error: return .red
        }
    }
}
