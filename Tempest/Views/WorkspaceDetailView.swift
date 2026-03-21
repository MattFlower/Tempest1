import SwiftUI
import GhosttyTerminal

/// Tracks a single terminal session tab.
struct SessionTab: Identifiable {
    let id = UUID()
    let terminalState: TerminalViewState
    let label: String
    var isAlive: Bool = true
}

struct WorkspaceDetailView: View {
    let workspace: TempestWorkspace
    @Bindable var manager: WorkspaceManager
    @State private var sessions: [SessionTab] = []
    @State private var selectedSessionID: UUID?
    @State private var sessionManager: SessionManager?
    @State private var errorMessage: String?
    @State private var showArchiveConfirmation = false
    @State private var sessionCounter = 0

    private var selectedSession: SessionTab? {
        guard let id = selectedSessionID else { return nil }
        return sessions.first { $0.id == id }
    }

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

            // Session tab bar (only show when there are 2+ sessions)
            if sessions.count > 1 {
                SessionTabBar(
                    sessions: sessions,
                    selectedID: $selectedSessionID,
                    onClose: { closeSession($0) }
                )
            }

            // Terminal or empty state
            if let session = selectedSession {
                TempestTerminalView(terminalState: session.terminalState)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(session.id) // Force SwiftUI to use separate views per session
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
            sessionCounter += 1
            let state = try sm.createNewSession(in: workspace.path)
            let tab = SessionTab(
                terminalState: state,
                label: sessionCounter == 1 ? "Session" : "Session \(sessionCounter)"
            )
            state.onClose = { [tabID = tab.id] _ in
                markSessionExited(tabID)
            }
            sessions.append(tab)
            selectedSessionID = tab.id
            updateWorkspaceStatus(.running)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startResumeSession() {
        guard let sm = sessionManager else { return }
        do {
            sessionCounter += 1
            let state = try sm.createResumeSession(in: workspace.path)
            let tab = SessionTab(
                terminalState: state,
                label: sessionCounter == 1 ? "Resume" : "Resume \(sessionCounter)"
            )
            state.onClose = { [tabID = tab.id] _ in
                markSessionExited(tabID)
            }
            sessions.append(tab)
            selectedSessionID = tab.id
            updateWorkspaceStatus(.running)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func closeSession(_ session: SessionTab) {
        sessions.removeAll { $0.id == session.id }
        // Select another session, or nil
        if selectedSessionID == session.id {
            selectedSessionID = sessions.last?.id
        }
        if sessions.isEmpty {
            updateWorkspaceStatus(.idle)
        }
    }

    private func markSessionExited(_ tabID: UUID) {
        if let idx = sessions.firstIndex(where: { $0.id == tabID }) {
            sessions[idx].isAlive = false
        }
        // If all sessions are dead, mark workspace as exited
        if sessions.allSatisfy({ !$0.isAlive }) {
            updateWorkspaceStatus(.exited)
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

// MARK: - Session Tab Bar

struct SessionTabBar: View {
    let sessions: [SessionTab]
    @Binding var selectedID: UUID?
    let onClose: (SessionTab) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(sessions) { session in
                    SessionTabButton(
                        session: session,
                        isSelected: session.id == selectedID,
                        onSelect: { selectedID = session.id },
                        onClose: { onClose(session) }
                    )
                }
            }
        }
        .background(.bar.opacity(0.5))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}

struct SessionTabButton: View {
    let session: SessionTab
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                Circle()
                    .fill(session.isAlive ? .green : .yellow)
                    .frame(width: 6, height: 6)

                Text(session.label)
                    .font(.caption)
                    .lineLimit(1)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? .white.opacity(0.1) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Workspace Toolbar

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
