import SwiftUI
import GhosttyTerminal


struct WorkspaceDetailView: View {
    let workspace: TempestWorkspace
    @Bindable var manager: WorkspaceManager
    let activityTracker: SessionActivityTracker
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
    @State private var activitySyncTimer: Timer?
    @State private var viewMode: WorkspaceViewMode = .terminal
    @State private var paletteMode: PaletteMode?
    @State private var showPRReview = false
    @State private var showOpenPR = false
    @State private var showLinkPR = false
    @State private var paneFullFrames: [UUID: CGRect] = [:]
    @State private var greenEdges: Set<GreenEdge> = []
    @Environment(\.historyStore) private var historyStore

    /// Only the selected workspace should respond to global keyboard shortcuts.
    private var isSelected: Bool {
        manager.selectedWorkspaceID == workspace.id
    }

    private var bookmarkManager: BookmarkManager {
        manager.bookmarkManager(for: workspace)
    }

    var body: some View {
        mainContentWithNotifications
            .environment(\.bookmarkManager, bookmarkManager)
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            if let error = errorMessage {
                ErrorBanner(message: error) {
                    errorMessage = nil
                }
            }

            toolbarContent

            // ZStack keeps terminal views alive across view mode switches.
            // Without this, switching to diff view destroys terminals and
            // switching back recreates them (same pattern as PaneView tab switching).
            ZStack {
                terminalContent
                    .opacity(viewMode == .terminal ? 1 : 0)
                    .allowsHitTesting(viewMode == .terminal)

                if viewMode == .dashboard {
                    DashboardView(
                        workspace: workspace,
                        draftManager: manager.draftManager,
                        monitor: manager.prMonitors[workspace.name],
                        onCheckNow: { Task { await manager.pollNow(workspace: workspace.name) } },
                        onViewDiff: { _ in
                            viewMode = .diffView
                        },
                        onDismissAbandon: { draft in Task { await manager.dismissDraft(draft, abandon: true) } },
                        onApprove: { draft in Task { await manager.approveDraft(draft) } }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if viewMode == .diffView {
                    diffViewContent
                }
            }
            .toolbar {
                viewModeToolbar
            }
            .overlay {
                if let mode = paletteMode {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { paletteMode = nil }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay {
                            switch mode {
                            case .commands:
                                CommandPaletteView(
                                    commands: buildCommands(),
                                    onDismiss: { paletteMode = nil }
                                )
                            case .files:
                                CommandPaletteView(
                                    workspacePath: workspace.path,
                                    onOpenInTab: { filePath in
                                        paletteMode = nil
                                        openFileInTab(filePath)
                                    },
                                    onOpenInPane: { filePath in
                                        paletteMode = nil
                                        openFileInPane(filePath)
                                    },
                                    onDismiss: { paletteMode = nil }
                                )
                            }
                        }
                }
            }

        }
        .onAppear {
            sessionManager = SessionManager(config: manager.config)
            restoreSavedState()
            consumePaneRecipe()
            startActivitySyncTimer()
        }
        .onDisappear {
            activitySyncTimer?.invalidate()
            activitySyncTimer = nil
        }
    }

    private var mainContentWithNotifications: some View {
        mainContentWithPaneNotifications
            .onReceive(NotificationCenter.default.publisher(for: .chatHistoryRequested)) { _ in
                guard isSelected else { return }
                addHistoryTab()
            }
            .onReceive(NotificationCenter.default.publisher(for: .fileOpenRequested)) { _ in
                guard isSelected else { return }
                paletteMode = .files
            }
            .onReceive(NotificationCenter.default.publisher(for: .newBrowserRequested)) { _ in
                guard isSelected else { return }
                addBrowserTab()
            }
            .onReceive(NotificationCenter.default.publisher(for: .openURLInBrowserTab)) { notification in
                guard isSelected else { return }
                if let url = notification.userInfo?["url"] as? String {
                    let paneID = notification.userInfo?["paneID"] as? UUID
                    if let paneID = paneID {
                        addBrowserTabToPane(paneID, url: url)
                    } else {
                        addBrowserTab(url: url)
                    }
                }
            }
    }

    private var mainContentWithPaneNotifications: some View {
        mainContentWithPaneNotifications2
            .onReceive(NotificationCenter.default.publisher(for: .splitPaneRequested)) { _ in
                guard isSelected else { return }
                splitFocusedPane()
            }
            .onReceive(NotificationCenter.default.publisher(for: .newShellRequested)) { _ in
                guard isSelected else { return }
                addShellTab()
            }
            .onReceive(NotificationCenter.default.publisher(for: .newSessionRequested)) { _ in
                guard isSelected else { return }
                addClaudeTab(resume: false)
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusNextPaneRequested)) { _ in
                guard isSelected else { return }
                focusNextPane()
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusPreviousPaneRequested)) { _ in
                guard isSelected else { return }
                focusPreviousPane()
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleMaximizePaneRequested)) { _ in
                guard isSelected else { return }
                toggleMaximize()
            }
            .onReceive(NotificationCenter.default.publisher(for: .resetPaneSizesRequested)) { _ in
                guard isSelected else { return }
                resetRatios()
            }
            .onReceive(NotificationCenter.default.publisher(for: .closeTabRequested)) { _ in
                guard isSelected else { return }
                closeSelectedTabInFocusedPane()
            }
    }

    private var mainContentWithPaneNotifications2: some View {
        mainContent
            .onReceive(NotificationCenter.default.publisher(for: .resizePaneLeftRequested)) { _ in
                guard isSelected else { return }
                resizeFocused(direction: -1)
            }
            .onReceive(NotificationCenter.default.publisher(for: .resizePaneRightRequested)) { _ in
                guard isSelected else { return }
                resizeFocused(direction: 1)
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusPaneLeftRequested)) { _ in
                guard isSelected else { return }
                focusPreviousPane()
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusPaneRightRequested)) { _ in
                guard isSelected else { return }
                focusNextPane()
            }
            .onReceive(NotificationCenter.default.publisher(for: .movePaneLeftRequested)) { _ in
                guard isSelected else { return }
                moveFocusedPane(direction: .left)
            }
            .onReceive(NotificationCenter.default.publisher(for: .movePaneRightRequested)) { _ in
                guard isSelected else { return }
                moveFocusedPane(direction: .right)
            }
            .onReceive(NotificationCenter.default.publisher(for: .commandPaletteRequested)) { _ in
                guard isSelected else { return }
                paletteMode = paletteMode == .commands ? nil : .commands
            }
            .onReceive(NotificationCenter.default.publisher(for: .prReviewRequested)) { _ in
                guard isSelected else { return }
                showPRReview = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .openPRRequested)) { _ in
                guard isSelected else { return }
                handleOpenPR()
            }
            .onReceive(NotificationCenter.default.publisher(for: .viewPRRequested)) { _ in
                guard isSelected else { return }
                handleViewPR()
            }
    }

    // MARK: - Toolbar Content

    @ToolbarContentBuilder
    private var viewModeToolbar: some ToolbarContent {
        if isSelected {
            ToolbarItem(placement: .principal) {
                Picker(selection: $viewMode) {
                    ForEach(WorkspaceViewMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
            }
        }
    }

    @ViewBuilder
    private var toolbarContent: some View {
        WorkspaceToolbar(
            workspace: workspace,
            hasPanes: rootNode != nil,
            onNewShell: { addShellTab() },
            onNewClaude: { addClaudeTab(resume: false) },
            onResumeClaude: { addClaudeTab(resume: true) },
            onNewBrowser: { addBrowserTab() },
            onNewHistory: { addHistoryTab() },
            onSplit: { splitFocusedPane() },
            onSplitClaude: { splitWithSession() },
            onSplitBrowser: { splitWithBrowser() },
            onSplitHistory: { splitWithHistory() },
            onOpenPR: { handleOpenPR() },
            hasOpenPR: manager.prStates[workspace.path.path] != nil,
            onViewPR: { handleViewPR() },
            onLinkPR: { showLinkPR = true },
            onPRReview: { showPRReview = true },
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
        .sheet(isPresented: $showPRReview) {
            if let repo = manager.repos.first(where: { $0.path == workspace.sourceRepo }) {
                PRReviewSheet(manager: manager, repo: repo) {
                    showPRReview = false
                }
            }
        }
        .sheet(isPresented: $showOpenPR) {
            if let repo = manager.repos.first(where: { $0.path == workspace.sourceRepo }),
               let vcsType = manager.vcsType(for: repo) {
                OpenPRSheet(
                    manager: manager,
                    workspace: workspace,
                    repo: repo,
                    vcsType: vcsType,
                    onDismiss: { showOpenPR = false },
                    onPRCreated: { url in
                        NotificationCenter.default.post(
                            name: .openURLInBrowserTab,
                            object: nil,
                            userInfo: ["url": url]
                        )
                    }
                )
            }
        }
        .sheet(isPresented: $showLinkPR) {
            if let repo = manager.repos.first(where: { $0.path == workspace.sourceRepo }) {
                LinkPRSheet(
                    manager: manager,
                    workspace: workspace,
                    repo: repo,
                    onDismiss: { showLinkPR = false }
                )
            }
        }
    }

    // MARK: - View Mode Content

    @ViewBuilder
    private var terminalContent: some View {
        if let node = rootNode {
            ZStack(alignment: .topLeading) {
                PaneTreeView(
                    node: node,
                    focusedPaneID: focusedPaneID,
                    isMaximized: isMaximized,
                    maximizedPaneID: maximizedPaneID,
                    workspacePath: workspace.path.path,
                    onSelectTab: { paneID, tabID in selectTab(tabID, inPane: paneID) },
                    onCloseTab: { paneID, tabID in closeTab(tabID, inPane: paneID) },
                    onAddShell: { paneID in addShellTabToPane(paneID) },
                    onAddClaude: { paneID in addClaudeTabToPane(paneID, resume: false) },
                    onResumeClaude: { paneID in addClaudeTabToPane(paneID, resume: true) },
                    onAddBrowser: { paneID in addBrowserTabToPane(paneID) },
                    onAddHistory: { paneID in addHistoryTabToPane(paneID) },
                    onFocusPane: { paneID in focusedPaneID = paneID },
                    onStartNewSession: { paneID in replaceDeadTabWithNewSession(inPane: paneID) },
                    onDividerDrag: { index, delta in handleDividerDrag(index: index, delta: delta) },
                    onDividerDragEnd: { resetDividerDrag() },
                    onMoveTab: { tabID, sourcePaneID, destPaneID, index in
                        moveTab(tabID, fromPane: sourcePaneID, toPane: destPaneID, atIndex: index)
                    },
                    onMoveTabToNewPane: { tabID, sourcePaneID, targetPaneID, direction in
                        moveTabToNewPane(tabID, fromPane: sourcePaneID, adjacentTo: targetPaneID, direction: direction)
                    }
                )
                .onPreferenceChange(PaneFullFramePreference.self) { frames in
                    paneFullFrames = frames
                }
                .onPreferenceChange(GreenEdgePreference.self) { edges in
                    greenEdges = edges
                }
            }
            .coordinateSpace(name: "terminalLayer")
            // Green edge indicators rendered above everything so they're visible
            // over terminal content
            .overlay {
                GeometryReader { _ in
                    ForEach(Array(greenEdges), id: \.self) { edge in
                        if let frame = paneFullFrames[edge.paneID] {
                            Rectangle()
                                .fill(Color.green)
                                .frame(width: 3, height: frame.height)
                                .position(
                                    x: edge.isLeading ? frame.minX + 1.5 : frame.maxX - 1.5,
                                    y: frame.midY
                                )
                        }
                    }
                }
                .allowsHitTesting(false)
            }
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

    @ViewBuilder
    private var diffViewContent: some View {
        if let vcsProvider = manager.vcsProvider(for: workspace) {
            let diffProvider = VCSDiffProvider(vcsProvider: vcsProvider)
            let aiProvider: AIContextProvider = {
                if let store = historyStore {
                    return HistoryAIContextProvider(store: store)
                }
                return NoOpAIContextProvider()
            }()
            DiffView(
                workspace: workspace,
                diffProvider: diffProvider,
                aiContextProvider: aiProvider,
                renderer: WebDiffRenderer(),
                onOpenInEditor: { filePath, line in
                    splitWithEditorFarRight(filePath: filePath, line: line)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView(
                "No VCS Provider",
                systemImage: "exclamationmark.triangle",
                description: Text("Could not detect a version control system for this workspace.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Pane State Sync

    private func syncPaneStateToManager() {
        let key = workspace.path.path
        if let node = rootNode {
            manager.paneStates[key] = node
        } else {
            manager.paneStates.removeValue(forKey: key)
        }
    }

    // MARK: - Tab Actions

    private func consumePaneRecipe() {
        let pathKey = workspace.path.path
        guard let recipe = manager.paneRecipes[pathKey] else { return }
        manager.paneRecipes.removeValue(forKey: pathKey)

        guard let sm = sessionManager else { return }
        guard rootNode == nil else { return }

        var panes: [Pane] = []
        for item in recipe.panes {
            let tab: PaneTab
            switch item.kind {
            case .shell:
                shellCounter += 1
                let state = sm.createShellSession(in: workspace.path)
                let label = shellCounter == 1 ? "Shell" : "Shell \(shellCounter)"
                tab = PaneTab(terminalState: state, kind: .shell, label: label)
                state.onClose = { [tabID = tab.id] _ in markTabExited(tabID) }
                wireTerminalURLHandler(state)
            case .claude:
                do {
                    claudeCounter += 1
                    let (state, settingsPath) = try sm.createNewHookedSession(in: workspace.path)
                    let label = claudeCounter == 1 ? "Claude" : "Claude \(claudeCounter)"
                    var claudeTab = PaneTab(terminalState: state, kind: .claude, label: label)
                    claudeTab.settingsFilePath = settingsPath
                    state.onClose = { [tabID = claudeTab.id] _ in markTabExited(tabID) }
                    wireTerminalURLHandler(state)
                    tab = claudeTab
                } catch {
                    errorMessage = error.localizedDescription
                    continue
                }
            case .browser:
                let browserState = BrowserTabState()
                if let url = item.url {
                    browserState.loadURL(url)
                }
                tab = PaneTab(browserState: browserState, kind: .browser, label: "Browser")
            case .historyViewer:
                tab = PaneTab(kind: .historyViewer, label: "Chat History")
            case .markdownViewer:
                tab = PaneTab(kind: .markdownViewer, label: "Markdown")
            case .editor:
                continue
            }
            let pane = Pane(tabs: [tab], selectedTabID: tab.id)
            panes.append(pane)
        }

        guard !panes.isEmpty else { return }
        if panes.count == 1 {
            rootNode = .leaf(panes[0])
        } else {
            let ratio = 1.0 / CGFloat(panes.count)
            rootNode = .split(
                id: UUID(),
                children: panes.map { .leaf($0) },
                ratios: Array(repeating: ratio, count: panes.count)
            )
        }
        focusedPaneID = panes.first?.id
        updateWorkspaceStatus()
        syncPaneStateToManager()
    }

    private func addHistoryTab() {
        let tab = PaneTab(kind: .historyViewer, label: "Chat History")
        addTabToFocusedPane(tab)
        syncPaneStateToManager()
    }

    private func addClaudeTab(resume: Bool) {
        guard let sm = sessionManager else { return }
        do {
            claudeCounter += 1
            let (state, settingsPath) = resume
                ? try sm.createResumeHookedSession(in: workspace.path)
                : try sm.createNewHookedSession(in: workspace.path)
            let label = resume
                ? (claudeCounter == 1 ? "Resume" : "Resume \(claudeCounter)")
                : (claudeCounter == 1 ? "Claude" : "Claude \(claudeCounter)")
            var tab = PaneTab(terminalState: state, kind: .claude, label: label)
            tab.settingsFilePath = settingsPath

            state.onClose = { [tabID = tab.id] _ in
                markTabExited(tabID)
            }
            wireTerminalURLHandler(state)

            addTabToFocusedPane(tab)
            updateWorkspaceStatus()
            syncPaneStateToManager()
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
        wireTerminalURLHandler(state)

        addTabToFocusedPane(tab)
        syncPaneStateToManager()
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
        wireTerminalURLHandler(state)

        rootNode = rootNode?.updatingPane(id: paneID) { pane in
            pane.tabs.append(tab)
            pane.selectedTabID = tab.id
        }
        focusedPaneID = paneID
        syncPaneStateToManager()
    }

    private func addClaudeTabToPane(_ paneID: UUID, resume: Bool) {
        guard let sm = sessionManager else { return }
        do {
            claudeCounter += 1
            let state = resume
                ? try sm.createResumeSession(in: workspace.path)
                : try sm.createNewSession(in: workspace.path)
            let label = resume
                ? (claudeCounter == 1 ? "Resume" : "Resume \(claudeCounter)")
                : (claudeCounter == 1 ? "Claude" : "Claude \(claudeCounter)")
            let tab = PaneTab(terminalState: state, kind: .claude, label: label)

            state.onClose = { [tabID = tab.id] _ in
                markTabExited(tabID)
            }
            wireTerminalURLHandler(state)

            rootNode = rootNode?.updatingPane(id: paneID) { pane in
                pane.tabs.append(tab)
                pane.selectedTabID = tab.id
            }
            focusedPaneID = paneID
            updateWorkspaceStatus()
            syncPaneStateToManager()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addHistoryTabToPane(_ paneID: UUID) {
        let tab = PaneTab(kind: .historyViewer, label: "Chat History")
        rootNode = rootNode?.updatingPane(id: paneID) { pane in
            pane.tabs.append(tab)
            pane.selectedTabID = tab.id
        }
        focusedPaneID = paneID
        syncPaneStateToManager()
    }

    private func addBrowserTab(url: String? = nil) {
        let state = BrowserTabState()
        if let url = url {
            state.loadURL(url)
        } else {
            state.shouldFocusURLBar = true
        }
        let tab = PaneTab(browserState: state, kind: .browser, label: "Browser")
        addTabToFocusedPane(tab)
        syncPaneStateToManager()
    }

    private func addBrowserTabToPane(_ paneID: UUID, url: String? = nil) {
        let state = BrowserTabState()
        if let url = url {
            state.loadURL(url)
        } else {
            state.shouldFocusURLBar = true
        }
        let tab = PaneTab(browserState: state, kind: .browser, label: "Browser")
        rootNode = rootNode?.updatingPane(id: paneID) { pane in
            pane.tabs.append(tab)
            pane.selectedTabID = tab.id
        }
        focusedPaneID = paneID
        syncPaneStateToManager()
    }

    private func splitWithBrowser(direction: SplitDirection = .right) {
        let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
        guard let anchorID = focusedID else { return }

        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        }

        let state = BrowserTabState()
        state.shouldFocusURLBar = true
        let tab = PaneTab(browserState: state, kind: .browser, label: "Browser")
        let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

        if let node = rootNode {
            switch direction {
            case .right: rootNode = node.addingPane(newPane, after: anchorID)
            case .left:  rootNode = node.addingPane(newPane, before: anchorID)
            }
        } else {
            rootNode = .leaf(newPane)
        }
        focusedPaneID = newPane.id
        syncPaneStateToManager()
    }

    private func addMarkdownTabToPane(_ paneID: UUID, filePath: String) {
        let fileName = (filePath as NSString).lastPathComponent
        let tab = PaneTab(kind: .markdownViewer, label: fileName, markdownFilePath: filePath)
        rootNode = rootNode?.updatingPane(id: paneID) { pane in
            pane.tabs.append(tab)
            pane.selectedTabID = tab.id
        }
        focusedPaneID = paneID
        syncPaneStateToManager()
    }

    private func addMarkdownTab(filePath: String) {
        let fileName = (filePath as NSString).lastPathComponent
        let tab = PaneTab(kind: .markdownViewer, label: fileName, markdownFilePath: filePath)
        addTabToFocusedPane(tab)
        syncPaneStateToManager()
    }
    private func replaceDeadTabWithNewSession(inPane paneID: UUID) {
        guard let node = rootNode,
              let pane = node.findPane(id: paneID) else { return }

        // Find the dead tab (failed resume)
        guard let deadTab = pane.tabs.first(where: { !$0.isAlive && $0.terminalState == nil }) else { return }

        // Remove dead tab
        rootNode = rootNode?.updatingPane(id: paneID) { p in
            p.tabs.removeAll { $0.id == deadTab.id }
        }

        // Focus this pane and add a new Claude session
        focusedPaneID = paneID
        addClaudeTab(resume: false)
        syncPaneStateToManager()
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
        syncPaneStateToManager()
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

        // Clean up hook settings file for this tab
        if let tab = pane.tabs.first(where: { $0.id == tabID }) {
            sessionManager?.cleanupSettingsFile(at: tab.settingsFilePath)
        }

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
        syncPaneStateToManager()
    }

    private func wireTerminalURLHandler(_ state: TerminalViewState) {
        state.onOpenURL = { urlString in
            NotificationCenter.default.post(
                name: .openURLInBrowserTab,
                object: nil,
                userInfo: ["url": urlString]
            )
        }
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

    // MARK: - Tab Drag & Drop

    private func moveTab(_ tabID: UUID, fromPane sourcePaneID: UUID, toPane destPaneID: UUID, atIndex index: Int) {
        guard let node = rootNode else { return }

        if let updated = node.movingTab(tabID, from: sourcePaneID, to: destPaneID, atIndex: index) {
            rootNode = updated
        } else {
            rootNode = nil
        }

        focusedPaneID = destPaneID

        if let maxID = maximizedPaneID, rootNode?.findPane(id: maxID) == nil {
            isMaximized = false
            maximizedPaneID = nil
        }

        updateWorkspaceStatus()
        syncPaneStateToManager()
    }

    private func moveTabToNewPane(_ tabID: UUID, fromPane sourcePaneID: UUID, adjacentTo targetPaneID: UUID, direction: SplitDirection) {
        guard let node = rootNode else { return }
        guard let sourcePane = node.findPane(id: sourcePaneID),
              let tab = sourcePane.tabs.first(where: { $0.id == tabID }) else { return }

        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        }

        let newPane = Pane(tabs: [tab], selectedTabID: tabID)

        // Remove tab from source
        var updated: PaneNode
        if sourcePane.tabs.count <= 1 {
            guard let remaining = node.removingPane(id: sourcePaneID) else {
                // Only one pane with one tab — just keep it as a leaf
                rootNode = .leaf(newPane)
                focusedPaneID = newPane.id
                syncPaneStateToManager()
                return
            }
            updated = remaining
        } else {
            updated = node.updatingPane(id: sourcePaneID) { pane in
                pane.tabs.removeAll { $0.id == tabID }
                if pane.selectedTabID == tabID {
                    pane.selectedTabID = pane.tabs.last?.id
                }
            }
        }

        // Insert new pane adjacent to target
        let anchorID = updated.findPane(id: targetPaneID) != nil
            ? targetPaneID
            : (updated.allPanes.first?.id ?? targetPaneID)
        switch direction {
        case .right: updated = updated.addingPane(newPane, after: anchorID)
        case .left: updated = updated.addingPane(newPane, before: anchorID)
        }

        rootNode = updated
        focusedPaneID = newPane.id
        updateWorkspaceStatus()
        syncPaneStateToManager()
    }

    // MARK: - Pane Actions

    private func splitFocusedPane(direction: SplitDirection = .right) {
        guard let sm = sessionManager else { return }
        let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
        guard let anchorID = focusedID else { return }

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
        wireTerminalURLHandler(state)

        let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

        if let node = rootNode {
            switch direction {
            case .right: rootNode = node.addingPane(newPane, after: anchorID)
            case .left:  rootNode = node.addingPane(newPane, before: anchorID)
            }
        } else {
            rootNode = .leaf(newPane)
        }
        focusedPaneID = newPane.id
        syncPaneStateToManager()
    }

    private func splitWithSession(direction: SplitDirection = .right) {
        guard let sm = sessionManager else { return }
        let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
        guard let anchorID = focusedID else { return }

        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        }

        do {
            claudeCounter += 1
            let state = try sm.createNewSession(in: workspace.path)
            let label = claudeCounter == 1 ? "Session" : "Session \(claudeCounter)"
            let tab = PaneTab(terminalState: state, kind: .claude, label: label)

            state.onClose = { [tabID = tab.id] _ in
                markTabExited(tabID)
            }
            wireTerminalURLHandler(state)

            let newPane = Pane(tabs: [tab], selectedTabID: tab.id)
            if let node = rootNode {
                switch direction {
                case .right: rootNode = node.addingPane(newPane, after: anchorID)
                case .left:  rootNode = node.addingPane(newPane, before: anchorID)
                }
            } else {
                rootNode = .leaf(newPane)
            }
            focusedPaneID = newPane.id
            updateWorkspaceStatus()
            syncPaneStateToManager()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func splitWithHistory(direction: SplitDirection = .right) {
        let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
        guard let anchorID = focusedID else { return }

        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        }

        let tab = PaneTab(kind: .historyViewer, label: "Chat History")
        let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

        if let node = rootNode {
            switch direction {
            case .right: rootNode = node.addingPane(newPane, after: anchorID)
            case .left:  rootNode = node.addingPane(newPane, before: anchorID)
            }
        } else {
            rootNode = .leaf(newPane)
        }
        focusedPaneID = newPane.id
        syncPaneStateToManager()
    }

    private func splitWithMarkdown(filePath: String) {
        let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
        guard let afterID = focusedID else { return }

        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        }

        let fileName = (filePath as NSString).lastPathComponent
        let tab = PaneTab(kind: .markdownViewer, label: fileName, markdownFilePath: filePath)
        let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

        if let node = rootNode {
            rootNode = node.addingPane(newPane, after: afterID)
        } else {
            rootNode = .leaf(newPane)
        }
        focusedPaneID = newPane.id
        syncPaneStateToManager()
    }

    private func addEditorTab(filePath: String) {
        guard let sm = sessionManager else { return }
        let fileName = (filePath as NSString).lastPathComponent
        let state = sm.createEditorSession(file: filePath, in: workspace.path)
        let tab = PaneTab(terminalState: state, kind: .editor, label: fileName, markdownFilePath: filePath)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }
        wireTerminalURLHandler(state)

        addTabToFocusedPane(tab)
        syncPaneStateToManager()
    }

    private func splitWithEditor(filePath: String) {
        guard let sm = sessionManager else { return }
        let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
        guard let afterID = focusedID else { return }

        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        }

        let fileName = (filePath as NSString).lastPathComponent
        let state = sm.createEditorSession(file: filePath, in: workspace.path)
        let tab = PaneTab(terminalState: state, kind: .editor, label: fileName, markdownFilePath: filePath)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }
        wireTerminalURLHandler(state)

        let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

        if let node = rootNode {
            rootNode = node.addingPane(newPane, after: afterID)
        } else {
            rootNode = .leaf(newPane)
        }
        focusedPaneID = newPane.id
        syncPaneStateToManager()
    }

    private func splitWithEditorFarRight(filePath: String, line: Int? = nil) {
        guard let sm = sessionManager else { return }
        guard let node = rootNode else { return }

        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        }

        let fileName = (filePath as NSString).lastPathComponent
        let state = sm.createEditorSession(file: filePath, line: line, in: workspace.path)
        let tab = PaneTab(terminalState: state, kind: .editor, label: fileName, markdownFilePath: filePath)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }
        wireTerminalURLHandler(state)

        let newPane = Pane(tabs: [tab], selectedTabID: tab.id)
        let lastPaneID = node.allPanes.last!.id
        rootNode = node.addingPane(newPane, after: lastPaneID)
        focusedPaneID = newPane.id
        viewMode = .terminal
        syncPaneStateToManager()
    }

    // MARK: - File-Type Dispatch

    private func openFileInTab(_ filePath: String) {
        if filePath.hasSuffix(".md") {
            addMarkdownTab(filePath: filePath)
        } else {
            addEditorTab(filePath: filePath)
        }
    }

    private func openFileInPane(_ filePath: String) {
        if filePath.hasSuffix(".md") {
            splitWithMarkdown(filePath: filePath)
        } else {
            splitWithEditor(filePath: filePath)
        }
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
        syncPaneStateToManager()
    }

    private func resetDividerDrag() {
        dividerDragStartRatios = nil
    }

    private func resetRatios() {
        guard case .split(let id, let children, _) = rootNode else { return }
        let count = CGFloat(children.count)
        let ratios = Array(repeating: 1.0 / count, count: children.count)
        rootNode = .split(id: id, children: children, ratios: ratios)
        syncPaneStateToManager()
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
        syncPaneStateToManager()
    }

    private func moveFocusedPane(direction: SplitDirection) {
        guard let node = rootNode else { return }
        guard let focusedID = focusedPaneID else { return }

        let panes = node.allPanes
        guard let idx = panes.firstIndex(where: { $0.id == focusedID }) else { return }

        let neighborIdx = direction == .left ? idx - 1 : idx + 1
        guard neighborIdx >= 0, neighborIdx < panes.count else { return }

        rootNode = node.swappingPanes(focusedID, panes[neighborIdx].id)
        syncPaneStateToManager()
    }

    // MARK: - Command Palette

    private func buildCommands() -> [PaletteCommand] {
        var commands: [PaletteCommand] = []

        // Tab-capable commands
        commands.append(PaletteCommand(
            id: "shell", label: "New Shell Tab", shortcutHint: "⌘⏎",
            canOpenAsPane: true
        ) { mode in
            switch mode {
            case .tab: addShellTab()
            case .paneLeft: splitFocusedPane(direction: .left)
            case .paneRight: splitFocusedPane(direction: .right)
            }
        })

        commands.append(PaletteCommand(
            id: "claude", label: "Claude", shortcutHint: "T",
            canOpenAsPane: true
        ) { mode in
            switch mode {
            case .tab: addClaudeTab(resume: false)
            case .paneLeft: splitWithSession(direction: .left)
            case .paneRight: splitWithSession(direction: .right)
            }
        })

        commands.append(PaletteCommand(
            id: "browser", label: "Browser", shortcutHint: "⌘⇧B",
            canOpenAsPane: true
        ) { mode in
            switch mode {
            case .tab: addBrowserTab()
            case .paneLeft: splitWithBrowser(direction: .left)
            case .paneRight: splitWithBrowser(direction: .right)
            }
        })

        commands.append(PaletteCommand(
            id: "history", label: "Chat History", shortcutHint: "⌘⇧H",
            canOpenAsPane: true
        ) { mode in
            switch mode {
            case .tab: addHistoryTab()
            case .paneLeft: splitWithHistory(direction: .left)
            case .paneRight: splitWithHistory(direction: .right)
            }
        })

        // Action-only commands
        commands.append(PaletteCommand(id: "closeTab", label: "Close Tab", shortcutHint: "⌘W") { _ in
            closeSelectedTabInFocusedPane()
        })

        commands.append(PaletteCommand(id: "splitPane", label: "Split Pane", shortcutHint: "D") { _ in
            splitFocusedPane()
        })

        commands.append(PaletteCommand(id: "focusNextPane", label: "Focus Next Pane", shortcutHint: "]") { _ in
            focusNextPane()
        })

        commands.append(PaletteCommand(id: "focusPrevPane", label: "Focus Previous Pane", shortcutHint: "[") { _ in
            focusPreviousPane()
        })

        commands.append(PaletteCommand(id: "focusPaneLeft", label: "Focus Pane Left", shortcutHint: "⌘⌥←") { _ in
            focusPreviousPane()
        })

        commands.append(PaletteCommand(id: "focusPaneRight", label: "Focus Pane Right", shortcutHint: "⌘⌥→") { _ in
            focusNextPane()
        })

        commands.append(PaletteCommand(id: "toggleMaximize", label: "Toggle Maximize Pane", shortcutHint: "⌘⇧⏎") { _ in
            toggleMaximize()
        })

        commands.append(PaletteCommand(id: "resetPaneSizes", label: "Reset Pane Sizes", shortcutHint: "⌘⇧=") { _ in
            resetRatios()
        })

        commands.append(PaletteCommand(id: "resizePaneLeft", label: "Resize Pane Left", shortcutHint: "⌘⌃←") { _ in
            resizeFocused(direction: -1)
        })

        commands.append(PaletteCommand(id: "resizePaneRight", label: "Resize Pane Right", shortcutHint: "⌘⌃→") { _ in
            resizeFocused(direction: 1)
        })

        commands.append(PaletteCommand(id: "movePaneLeft", label: "Move Pane Left", shortcutHint: "⌘⇧←") { _ in
            moveFocusedPane(direction: .left)
        })

        commands.append(PaletteCommand(id: "movePaneRight", label: "Move Pane Right", shortcutHint: "⌘⇧→") { _ in
            moveFocusedPane(direction: .right)
        })

        // View modes
        commands.append(PaletteCommand(id: "dashboardView", label: "Dashboard View", shortcutHint: "⌘⇧1") { _ in
            viewMode = .dashboard
        })

        commands.append(PaletteCommand(id: "terminalView", label: "Terminal View", shortcutHint: "⌘⇧2") { _ in
            viewMode = .terminal
        })

        commands.append(PaletteCommand(id: "diffView", label: "Diff View", shortcutHint: "⌘⇧3") { _ in
            viewMode = .diffView
        })

        // Sidebar toggle
        commands.append(PaletteCommand(id: "toggleSidebar", label: "Toggle Sidebar", shortcutHint: "\\") { _ in
            NotificationCenter.default.post(name: .toggleSidebarRequested, object: nil)
        })

        commands.append(PaletteCommand(id: "openPR", label: "Open PR", shortcutHint: "⌘⌥R") { _ in
            handleOpenPR()
        })

        commands.append(PaletteCommand(id: "viewPR", label: "View PR in Browser") { _ in
            handleViewPR()
        })

        // App-level commands (via notifications)
        commands.append(PaletteCommand(id: "openRepo", label: "Open Repository...", shortcutHint: "⌘O") { _ in
            NotificationCenter.default.post(name: .openRepositoryRequested, object: nil)
        })

        commands.append(PaletteCommand(id: "newWorkspace", label: "New Workspace", shortcutHint: "⌘⇧N") { _ in
            NotificationCenter.default.post(name: .newWorkspaceRequested, object: nil)
        })

        // Workspace switching
        for digit in 1...9 {
            commands.append(PaletteCommand(
                id: "workspace\(digit)",
                label: "Switch to Workspace \(digit)",
                shortcutHint: "⌘\(digit)"
            ) { [manager] _ in
                let allWorkspaces = manager.workspaces
                let index = digit - 1
                if index < allWorkspaces.count {
                    manager.selectedWorkspaceID = allWorkspaces[index].id
                }
            })
        }

        return commands
    }

    // MARK: - Session Restore

    private func restoreSavedState() {
        let pathKey = workspace.path.path
        guard let savedState = manager.savedSessionState,
              let workspaceState = savedState.workspaces[pathKey] else { return }

        // Consume this workspace's saved state so it's not restored again
        manager.savedSessionState?.workspaces.removeValue(forKey: pathKey)

        guard let sm = sessionManager else { return }

        rootNode = restoreNode(workspaceState.paneTree, sessionManager: sm)
        focusedPaneID = rootNode?.allPanes.first?.id
        syncPaneStateToManager()
        updateWorkspaceStatus()
    }

    private func restoreNode(_ state: PaneNodeState, sessionManager sm: SessionManager) -> PaneNode? {
        switch state {
        case .leaf(let paneState):
            var tabs: [PaneTab] = []
            for tabState in paneState.tabs {
                if let tab = restoreTab(tabState, sessionManager: sm) {
                    tabs.append(tab)
                }
            }
            guard !tabs.isEmpty else { return nil }
            let selectedID: UUID?
            if paneState.selectedTabIndex >= 0, paneState.selectedTabIndex < tabs.count {
                selectedID = tabs[paneState.selectedTabIndex].id
            } else {
                selectedID = tabs.first?.id
            }
            return .leaf(Pane(tabs: tabs, selectedTabID: selectedID))

        case .split(let children, let ratios):
            let restoredChildren = children.compactMap { restoreNode($0, sessionManager: sm) }
            guard !restoredChildren.isEmpty else { return nil }
            if restoredChildren.count == 1 { return restoredChildren[0] }
            let adjustedRatios: [CGFloat]
            if restoredChildren.count == children.count {
                adjustedRatios = ratios
            } else {
                let r = 1.0 / CGFloat(restoredChildren.count)
                adjustedRatios = Array(repeating: r, count: restoredChildren.count)
            }
            return .split(id: UUID(), children: restoredChildren, ratios: adjustedRatios)
        }
    }

    private func restoreTab(_ state: PaneTabState, sessionManager sm: SessionManager) -> PaneTab? {
        switch state.kind {
        case .claude:
            return restoreClaudeTab(state, sessionManager: sm)
        case .shell:
            return restoreShellTab(state, sessionManager: sm)
        case .historyViewer:
            return PaneTab(kind: .historyViewer, label: state.label)
        case .browser:
            return restoreBrowserTab(state)
        case .markdownViewer:
            return PaneTab(kind: .markdownViewer, label: state.label, markdownFilePath: state.markdownViewerState?.filePath)
        case .editor:
            return restoreEditorTab(state)
        }
    }

    private func restoreClaudeTab(_ state: PaneTabState, sessionManager sm: SessionManager) -> PaneTab? {
        do {
            let termState: TerminalViewState
            let settingsPath: String
            if let sessionID = state.sessionID {
                (termState, settingsPath) = try sm.createResumeHookedSessionByID(sessionID, in: workspace.path)
            } else {
                (termState, settingsPath) = try sm.createResumeHookedSession(in: workspace.path)
            }
            claudeCounter += 1
            var tab = PaneTab(terminalState: termState, kind: .claude, label: state.label)
            tab.settingsFilePath = settingsPath
            termState.onClose = { [tabID = tab.id] _ in
                replaceFailedResumeTab(tabID)
            }
            wireTerminalURLHandler(termState)
            return tab
        } catch {
            // Resume failed — create a placeholder dead tab
            claudeCounter += 1
            return PaneTab(terminalState: nil, kind: .claude, label: "\(state.label) (failed to resume)", isAlive: false)
        }
    }

    /// When a restored Claude session exits immediately (e.g. empty session),
    /// replace it with a fresh session instead of closing the tab.
    private func replaceFailedResumeTab(_ tabID: UUID) {
        guard let sm = sessionManager, let node = rootNode else {
            markTabExited(tabID)
            return
        }
        // Find which pane contains this tab
        for pane in node.allPanes {
            if let tab = pane.tabs.first(where: { $0.id == tabID }) {
                // Replace with a fresh Claude session in the same pane
                do {
                    let (newTermState, settingsPath) = try sm.createNewHookedSession(in: workspace.path)
                    var newTab = PaneTab(terminalState: newTermState, kind: .claude, label: tab.label)
                    newTab.settingsFilePath = settingsPath
                    newTermState.onClose = { [newTabID = newTab.id] _ in
                        markTabExited(newTabID)
                    }
                    wireTerminalURLHandler(newTermState)
                    rootNode = rootNode?.updatingPane(id: pane.id) { p in
                        if let idx = p.tabs.firstIndex(where: { $0.id == tabID }) {
                            p.tabs[idx] = newTab
                            p.selectedTabID = newTab.id
                        }
                    }
                    syncPaneStateToManager()
                } catch {
                    markTabExited(tabID)
                }
                return
            }
        }
        markTabExited(tabID)
    }

    private func restoreShellTab(_ state: PaneTabState, sessionManager sm: SessionManager) -> PaneTab? {
        shellCounter += 1
        let termState = sm.createShellSession(in: workspace.path)
        let tab = PaneTab(terminalState: termState, kind: .shell, label: state.label)
        termState.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }
        wireTerminalURLHandler(termState)
        return tab
    }

    private func restoreBrowserTab(_ state: PaneTabState) -> PaneTab? {
        let browserState = BrowserTabState()
        if let url = state.browserURL, !url.isEmpty {
            browserState.loadURL(url)
        }
        return PaneTab(browserState: browserState, kind: .browser, label: state.label)
    }

    private func restoreEditorTab(_ state: PaneTabState) -> PaneTab? {
        guard let sm = sessionManager, let filePath = state.editorFilePath else { return nil }
        let termState = sm.createEditorSession(file: filePath, in: workspace.path)
        let tab = PaneTab(terminalState: termState, kind: .editor, label: state.label, markdownFilePath: filePath)
        termState.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }
        wireTerminalURLHandler(termState)
        return tab
    }

    // MARK: - Activity State Sync

    private func startActivitySyncTimer() {
        activitySyncTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                syncActivityStates()
            }
        }
    }

    private func syncActivityStates() {
        guard let node = rootNode else { return }

        let workspacePath = workspace.path.standardizedFileURL.path
        let workspacePIDs = activityTracker.pids(forCWD: workspacePath)
        guard !workspacePIDs.isEmpty else { return }

        let aggregateState = activityTracker.aggregateState(for: workspacePIDs)

        var newNode = node
        var updated = false
        for pane in node.allPanes {
            for tab in pane.tabs where tab.kind == .claude && tab.isAlive {
                let tabState: ActivityState?
                if let pid = tab.processID {
                    tabState = activityTracker.activityState(for: pid)
                } else {
                    tabState = aggregateState
                }

                if let state = tabState, tab.activityState != state {
                    newNode = newNode.updatingPane(id: pane.id) { p in
                        if let idx = p.tabs.firstIndex(where: { $0.id == tab.id }) {
                            p.tabs[idx].activityState = state
                        }
                    }
                    updated = true
                }
            }
        }
        if updated {
            rootNode = newNode
            updateWorkspaceStatus()
            syncPaneStateToManager()
        }
    }

    // MARK: - Status & Archive

    private func updateWorkspaceStatus() {
        let status = rootNode?.derivedWorkspaceStatus ?? .idle
        if let idx = manager.workspaces.firstIndex(where: { $0.id == workspace.id }) {
            manager.workspaces[idx].status = status
        }
    }

    private func handleOpenPR() {
        if let prState = manager.prStates[workspace.path.path] {
            updatePR(bookmarkName: prState.bookmarkName)
        } else {
            showOpenPR = true
        }
    }

    private func handleViewPR() {
        // Fast path: PR URL already known
        if let prState = manager.prStates[workspace.path.path] {
            addBrowserTab(url: prState.prURL)
            return
        }

        // Slow path: discover via gh CLI
        guard let repo = manager.repos.first(where: { $0.path == workspace.sourceRepo }) else { return }

        Task {
            do {
                let coordinator = OpenPRCoordinator(manager: manager)
                let url = try await coordinator.lookupPRURL(workspace: workspace, repo: repo)

                // Cache for future use
                let vcsType = manager.vcsType(for: repo)
                let bookmarkName: String?
                if vcsType == .jj {
                    bookmarkName = try? await manager.vcsProvider(for: workspace)?.bookmarkName(for: workspace)
                } else {
                    bookmarkName = nil
                }
                manager.prStates[workspace.path.path] = OpenPRState(
                    bookmarkName: bookmarkName,
                    prURL: url
                )

                addBrowserTab(url: url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func updatePR(bookmarkName: String?) {
        guard let repo = manager.repos.first(where: { $0.path == workspace.sourceRepo }) else { return }
        Task {
            do {
                let coordinator = OpenPRCoordinator(manager: manager)
                try await coordinator.updatePR(workspace: workspace, repo: repo, bookmarkName: bookmarkName)
            } catch {
                manager.errorMessage = error.localizedDescription
            }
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
    let onNewShell: () -> Void
    let onNewClaude: () -> Void
    let onResumeClaude: () -> Void
    let onNewBrowser: () -> Void
    let onNewHistory: () -> Void
    let onSplit: () -> Void
    let onSplitClaude: () -> Void
    let onSplitBrowser: () -> Void
    let onSplitHistory: () -> Void
    let onOpenPR: () -> Void
    let hasOpenPR: Bool
    let onViewPR: () -> Void
    let onLinkPR: () -> Void
    let onPRReview: () -> Void
    let onArchive: () -> Void

    var body: some View {
        HStack {
            Text(workspace.name)
                .font(.headline)
                .accessibilityIdentifier("workspace-title")

            StatusBadge(status: workspace.status)

            Spacer()

            Menu {
                Button("Shell") { onNewShell() }
                Button("Claude") { onNewClaude() }
                Button("Claude (continue)") { onResumeClaude() }
                Button("Browser") { onNewBrowser() }
                Button("Chat History") { onNewHistory() }
            } label: {
                Text("New")
            } primaryAction: {
                onNewShell()
            }
            .accessibilityIdentifier("new-button")

            if hasPanes {
                Menu {
                    Button("Shell") { onSplit() }
                    Button("Claude") { onSplitClaude() }
                    Button("Browser") { onSplitBrowser() }
                    Button("Chat History") { onSplitHistory() }
                } label: {
                    Text("Split")
                } primaryAction: {
                    onSplit()
                }
                .accessibilityIdentifier("split-pane-button")
            }

            Menu {
                Button(hasOpenPR ? "Update PR" : "Open PR") { onOpenPR() }
                Button("Link PR") { onLinkPR() }
                Button("View PR in Browser") { onViewPR() }
                Button("PR Review") { onPRReview() }
            } label: {
                Label("PR", systemImage: "arrow.triangle.pull")
            }
            .help("Pull Request actions")
            .accessibilityIdentifier("pr-menu-button")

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
        case .working: return "WORKING"
        case .needsInput: return "NEEDS INPUT"
        case .exited: return "EXITED"
        case .error: return "ERROR"
        }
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

// MARK: - Notification Handlers ViewModifiers

/// Split into two modifiers so the Swift type checker can handle each chain.

private struct PaneNotificationHandlers: ViewModifier {
    let isSelected: Bool
    let onSplitPane: () -> Void
    let onNewShell: () -> Void
    let onNewSession: () -> Void
    let onFocusNext: () -> Void
    let onFocusPrevious: () -> Void
    let onToggleMaximize: () -> Void
    let onResetSizes: () -> Void
    let onCloseTab: () -> Void
    let onResizeLeft: () -> Void
    let onResizeRight: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .splitPaneRequested)) { _ in
                guard isSelected else { return }
                onSplitPane()
            }
            .onReceive(NotificationCenter.default.publisher(for: .newShellRequested)) { _ in
                guard isSelected else { return }
                onNewShell()
            }
            .onReceive(NotificationCenter.default.publisher(for: .newSessionRequested)) { _ in
                guard isSelected else { return }
                onNewSession()
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusNextPaneRequested)) { _ in
                guard isSelected else { return }
                onFocusNext()
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusPreviousPaneRequested)) { _ in
                guard isSelected else { return }
                onFocusPrevious()
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleMaximizePaneRequested)) { _ in
                guard isSelected else { return }
                onToggleMaximize()
            }
            .onReceive(NotificationCenter.default.publisher(for: .resetPaneSizesRequested)) { _ in
                guard isSelected else { return }
                onResetSizes()
            }
            .onReceive(NotificationCenter.default.publisher(for: .closeTabRequested)) { _ in
                guard isSelected else { return }
                onCloseTab()
            }
            .onReceive(NotificationCenter.default.publisher(for: .resizePaneLeftRequested)) { _ in
                guard isSelected else { return }
                onResizeLeft()
            }
            .onReceive(NotificationCenter.default.publisher(for: .resizePaneRightRequested)) { _ in
                guard isSelected else { return }
                onResizeRight()
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusPaneLeftRequested)) { _ in
                guard isSelected else { return }
                onFocusPrevious()
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusPaneRightRequested)) { _ in
                guard isSelected else { return }
                onFocusNext()
            }
    }
}

private struct BrowserAndViewModeNotificationHandlers: ViewModifier {
    let isSelected: Bool
    let onChatHistory: () -> Void
    let onNewBrowser: () -> Void
    let onOpenURL: (String, UUID?) -> Void
    let onViewModeDashboard: () -> Void
    let onViewModeTerminal: () -> Void
    let onViewModeDiff: () -> Void
    let onOpenPR: () -> Void
    let onViewPR: () -> Void
    let onPRReview: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .chatHistoryRequested)) { _ in
                guard isSelected else { return }
                onChatHistory()
            }
            .onReceive(NotificationCenter.default.publisher(for: .newBrowserRequested)) { _ in
                guard isSelected else { return }
                onNewBrowser()
            }
            .onReceive(NotificationCenter.default.publisher(for: .openURLInBrowserTab)) { notification in
                guard isSelected else { return }
                if let url = notification.userInfo?["url"] as? String,
                   let paneID = notification.userInfo?["paneID"] as? UUID {
                    onOpenURL(url, paneID)
                } else if let url = notification.userInfo?["url"] as? String {
                    onOpenURL(url, nil)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .viewModeDashboardRequested)) { _ in
                guard isSelected else { return }
                onViewModeDashboard()
            }
            .onReceive(NotificationCenter.default.publisher(for: .viewModeTerminalRequested)) { _ in
                guard isSelected else { return }
                onViewModeTerminal()
            }
            .onReceive(NotificationCenter.default.publisher(for: .viewModeDiffRequested)) { _ in
                guard isSelected else { return }
                onViewModeDiff()
            }
            .onReceive(NotificationCenter.default.publisher(for: .openPRRequested)) { _ in
                guard isSelected else { return }
                onOpenPR()
            }
            .onReceive(NotificationCenter.default.publisher(for: .viewPRRequested)) { _ in
                guard isSelected else { return }
                onViewPR()
            }
            .onReceive(NotificationCenter.default.publisher(for: .prReviewRequested)) { _ in
                guard isSelected else { return }
                onPRReview()
            }
    }
}

/// Combines both notification handler groups into a single modifier for convenience.
private struct WorkspaceNotificationHandlers: ViewModifier {
    let isSelected: Bool
    let onSplitPane: () -> Void
    let onNewShell: () -> Void
    let onNewSession: () -> Void
    let onFocusNext: () -> Void
    let onFocusPrevious: () -> Void
    let onToggleMaximize: () -> Void
    let onResetSizes: () -> Void
    let onCloseTab: () -> Void
    let onResizeLeft: () -> Void
    let onResizeRight: () -> Void
    let onChatHistory: () -> Void
    let onNewBrowser: () -> Void
    let onOpenURL: (String, UUID?) -> Void
    let onViewModeDashboard: () -> Void
    let onViewModeTerminal: () -> Void
    let onViewModeDiff: () -> Void
    let onOpenPR: () -> Void
    let onViewPR: () -> Void
    let onPRReview: () -> Void

    func body(content: Content) -> some View {
        content
            .modifier(PaneNotificationHandlers(
                isSelected: isSelected,
                onSplitPane: onSplitPane,
                onNewShell: onNewShell,
                onNewSession: onNewSession,
                onFocusNext: onFocusNext,
                onFocusPrevious: onFocusPrevious,
                onToggleMaximize: onToggleMaximize,
                onResetSizes: onResetSizes,
                onCloseTab: onCloseTab,
                onResizeLeft: onResizeLeft,
                onResizeRight: onResizeRight
            ))
            .modifier(BrowserAndViewModeNotificationHandlers(
                isSelected: isSelected,
                onChatHistory: onChatHistory,
                onNewBrowser: onNewBrowser,
                onOpenURL: onOpenURL,
                onViewModeDashboard: onViewModeDashboard,
                onViewModeTerminal: onViewModeTerminal,
                onViewModeDiff: onViewModeDiff,
                onOpenPR: onOpenPR,
                onViewPR: onViewPR,
                onPRReview: onPRReview
            ))
    }
}
