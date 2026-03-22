import SwiftUI
import GhosttyTerminal

struct WorkspaceDetailView: View {
    let workspace: TempestWorkspace
    @Bindable var manager: WorkspaceManager
    @State private var rootNode: PaneNode?
    @State private var focusedPaneID: UUID?
    @State private var isMaximized: Bool = false
    @State private var maximizedPaneID: UUID?
    @State private var sessionManager: SessionManager?
    @State private var errorMessage: String?
    @State private var showArchiveConfirmation = false
    @State private var claudeCounter = 0
    @State private var shellCounter = 0
    @State private var dividerDragStartRatios: [CGFloat]?
    @State private var containerWidth: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            if let error = errorMessage {
                ErrorBanner(message: error) {
                    errorMessage = nil
                }
            }

            WorkspaceToolbar(
                workspace: workspace,
                hasPanes: rootNode != nil,
                onNewSession: { addClaudeTab(resume: false) },
                onResumeSession: { addClaudeTab(resume: true) },
                onNewShell: { addShellTab() },
                onSplit: { splitFocusedPane() },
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

            if let node = rootNode {
                PaneTreeView(
                    node: node,
                    focusedPaneID: focusedPaneID,
                    isMaximized: isMaximized,
                    maximizedPaneID: maximizedPaneID,
                    onSelectTab: { paneID, tabID in selectTab(tabID, inPane: paneID) },
                    onCloseTab: { paneID, tabID in closeTab(tabID, inPane: paneID) },
                    onAddShell: { paneID in addShellTabToPane(paneID) },
                    onFocusPane: { paneID in focusedPaneID = paneID },
                    onDividerDrag: { index, delta in handleDividerDrag(index: index, delta: delta) },
                    onDividerDragEnd: { resetDividerDrag() }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(GeometryReader { geo in
                    Color.clear.onAppear { containerWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, new in containerWidth = new }
                })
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
        .onReceive(NotificationCenter.default.publisher(for: .splitPaneRequested)) { _ in
            splitFocusedPane()
        }
        .onReceive(NotificationCenter.default.publisher(for: .newShellRequested)) { _ in
            addShellTab()
        }
        .onReceive(NotificationCenter.default.publisher(for: .newSessionRequested)) { _ in
            addClaudeTab(resume: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusNextPaneRequested)) { _ in
            focusNextPane()
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusPreviousPaneRequested)) { _ in
            focusPreviousPane()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleMaximizePaneRequested)) { _ in
            toggleMaximize()
        }
        .onReceive(NotificationCenter.default.publisher(for: .resetPaneSizesRequested)) { _ in
            resetRatios()
        }
        .onReceive(NotificationCenter.default.publisher(for: .closeTabRequested)) { _ in
            closeSelectedTabInFocusedPane()
        }
        .onReceive(NotificationCenter.default.publisher(for: .resizePaneLeftRequested)) { _ in
            resizeFocused(direction: -1)
        }
        .onReceive(NotificationCenter.default.publisher(for: .resizePaneRightRequested)) { _ in
            resizeFocused(direction: 1)
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusPaneLeftRequested)) { _ in
            focusPreviousPane()
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusPaneRightRequested)) { _ in
            focusNextPane()
        }
    }

    // MARK: - Tab Actions

    private func addClaudeTab(resume: Bool) {
        guard let sm = sessionManager else { return }
        do {
            claudeCounter += 1
            let state = resume
                ? try sm.createResumeSession(in: workspace.path)
                : try sm.createNewSession(in: workspace.path)
            let label = resume
                ? (claudeCounter == 1 ? "Resume" : "Resume \(claudeCounter)")
                : (claudeCounter == 1 ? "Session" : "Session \(claudeCounter)")
            let tab = PaneTab(terminalState: state, kind: .claude, label: label)

            state.onClose = { [tabID = tab.id] _ in
                markTabExited(tabID)
            }

            addTabToFocusedPane(tab)
            updateWorkspaceStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addShellTab() {
        guard let sm = sessionManager else { return }
        shellCounter += 1
        let state = sm.createShellSession(in: workspace.path)
        let label = shellCounter == 1 ? "Shell" : "Shell \(shellCounter)"
        let tab = PaneTab(terminalState: state, kind: .shell, label: label)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }

        addTabToFocusedPane(tab)
    }

    private func addShellTabToPane(_ paneID: UUID) {
        guard let sm = sessionManager else { return }
        shellCounter += 1
        let state = sm.createShellSession(in: workspace.path)
        let label = shellCounter == 1 ? "Shell" : "Shell \(shellCounter)"
        let tab = PaneTab(terminalState: state, kind: .shell, label: label)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }

        rootNode = rootNode?.updatingPane(id: paneID) { pane in
            pane.tabs.append(tab)
            pane.selectedTabID = tab.id
        }
        focusedPaneID = paneID
    }

    private func addTabToFocusedPane(_ tab: PaneTab) {
        if let focusedID = focusedPaneID, rootNode != nil {
            rootNode = rootNode?.updatingPane(id: focusedID) { pane in
                pane.tabs.append(tab)
                pane.selectedTabID = tab.id
            }
        } else {
            let pane = Pane(tabs: [tab], selectedTabID: tab.id)
            rootNode = .leaf(pane)
            focusedPaneID = pane.id
        }
    }

    private func selectTab(_ tabID: UUID, inPane paneID: UUID) {
        rootNode = rootNode?.updatingPane(id: paneID) { pane in
            pane.selectedTabID = tabID
        }
        focusedPaneID = paneID
    }

    private func closeTab(_ tabID: UUID, inPane paneID: UUID) {
        guard let node = rootNode else { return }
        guard let pane = node.findPane(id: paneID) else { return }

        if pane.tabs.count <= 1 {
            rootNode = node.removingPane(id: paneID)
            if focusedPaneID == paneID {
                focusedPaneID = rootNode?.allPanes.first?.id
            }
            if isMaximized && maximizedPaneID == paneID {
                isMaximized = false
                maximizedPaneID = nil
            }
        } else {
            rootNode = node.updatingPane(id: paneID) { p in
                p.tabs.removeAll { $0.id == tabID }
                if p.selectedTabID == tabID {
                    p.selectedTabID = p.tabs.last?.id
                }
            }
        }
        updateWorkspaceStatus()
    }

    private func markTabExited(_ tabID: UUID) {
        guard let node = rootNode else { return }
        for pane in node.allPanes {
            if pane.tabs.contains(where: { $0.id == tabID }) {
                closeTab(tabID, inPane: pane.id)
                return
            }
        }
    }

    private func closeSelectedTabInFocusedPane() {
        guard let focusedID = focusedPaneID,
              let node = rootNode,
              let pane = node.findPane(id: focusedID),
              let selectedTabID = pane.selectedTabID else { return }
        closeTab(selectedTabID, inPane: focusedID)
    }

    // MARK: - Pane Actions

    private func splitFocusedPane() {
        guard let sm = sessionManager else { return }
        let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
        guard let afterID = focusedID else { return }

        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        }

        shellCounter += 1
        let state = sm.createShellSession(in: workspace.path)
        let label = shellCounter == 1 ? "Shell" : "Shell \(shellCounter)"
        let tab = PaneTab(terminalState: state, kind: .shell, label: label)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }

        let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

        if let node = rootNode {
            rootNode = node.addingPane(newPane, after: afterID)
        } else {
            rootNode = .leaf(newPane)
        }
        focusedPaneID = newPane.id
    }

    // MARK: - Focus Navigation

    private func focusNextPane() {
        guard !isMaximized, let node = rootNode else { return }
        let panes = node.allPanes
        guard let currentID = focusedPaneID,
              let idx = panes.firstIndex(where: { $0.id == currentID }) else { return }
        let nextIdx = (idx + 1) % panes.count
        focusedPaneID = panes[nextIdx].id
    }

    private func focusPreviousPane() {
        guard !isMaximized, let node = rootNode else { return }
        let panes = node.allPanes
        guard let currentID = focusedPaneID,
              let idx = panes.firstIndex(where: { $0.id == currentID }) else { return }
        let prevIdx = (idx - 1 + panes.count) % panes.count
        focusedPaneID = panes[prevIdx].id
    }

    // MARK: - Maximize

    private func toggleMaximize() {
        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        } else if let focusedID = focusedPaneID {
            isMaximized = true
            maximizedPaneID = focusedID
        }
    }

    // MARK: - Divider Drag

    private func handleDividerDrag(index: Int, delta: CGFloat) {
        guard case .split(let id, let children, var ratios) = rootNode,
              containerWidth > 0 else { return }

        if dividerDragStartRatios == nil {
            dividerDragStartRatios = ratios
        }
        guard let startRatios = dividerDragStartRatios else { return }

        let deltaPct = delta / containerWidth
        var newLeft = startRatios[index] + deltaPct
        var newRight = startRatios[index + 1] - deltaPct

        let minRatio: CGFloat = 0.1
        if newLeft < minRatio { newLeft = minRatio; newRight = startRatios[index] + startRatios[index + 1] - minRatio }
        if newRight < minRatio { newRight = minRatio; newLeft = startRatios[index] + startRatios[index + 1] - minRatio }

        ratios = startRatios
        ratios[index] = newLeft
        ratios[index + 1] = newRight
        rootNode = .split(id: id, children: children, ratios: ratios)
    }

    private func resetDividerDrag() {
        dividerDragStartRatios = nil
    }

    private func resetRatios() {
        guard case .split(let id, let children, _) = rootNode else { return }
        let count = CGFloat(children.count)
        let ratios = Array(repeating: 1.0 / count, count: children.count)
        rootNode = .split(id: id, children: children, ratios: ratios)
    }

    private func resizeFocused(direction: CGFloat) {
        guard case .split(let id, let children, var ratios) = rootNode else { return }
        guard let focusedID = focusedPaneID else { return }

        let panes = rootNode?.allPanes ?? []
        guard let idx = panes.firstIndex(where: { $0.id == focusedID }),
              idx < ratios.count else { return }

        let step: CGFloat = 0.05
        let delta = direction * step

        let neighborIdx = direction > 0 ? idx + 1 : idx - 1
        guard neighborIdx >= 0, neighborIdx < ratios.count else { return }

        let minRatio: CGFloat = 0.1
        let newFocused = ratios[idx] + delta
        let newNeighbor = ratios[neighborIdx] - delta
        guard newFocused >= minRatio, newNeighbor >= minRatio else { return }

        ratios[idx] = newFocused
        ratios[neighborIdx] = newNeighbor
        rootNode = .split(id: id, children: children, ratios: ratios)
    }

    // MARK: - Status & Archive

    private func updateWorkspaceStatus() {
        let status = rootNode?.derivedWorkspaceStatus ?? .idle
        if let idx = manager.workspaces.firstIndex(where: { $0.id == workspace.id }) {
            manager.workspaces[idx].status = status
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
}

// MARK: - Workspace Toolbar

struct WorkspaceToolbar: View {
    let workspace: TempestWorkspace
    let hasPanes: Bool
    let onNewSession: () -> Void
    let onResumeSession: () -> Void
    let onNewShell: () -> Void
    let onSplit: () -> Void
    let onArchive: () -> Void

    var body: some View {
        HStack {
            Text(workspace.name)
                .font(.headline)
                .accessibilityIdentifier("workspace-title")

            StatusBadge(status: workspace.status)

            Spacer()

            Button("New Session") { onNewSession() }
                .accessibilityIdentifier("new-session-button")

            Button("Resume") { onResumeSession() }
                .accessibilityIdentifier("resume-session-button")

            Button("Shell") { onNewShell() }
                .accessibilityIdentifier("new-shell-button")

            if hasPanes {
                Button("Split") { onSplit() }
                    .accessibilityIdentifier("split-pane-button")
            }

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
