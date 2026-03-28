import SwiftUI

extension Notification.Name {
    static let newWorkspaceRequested = Notification.Name("newWorkspaceRequested")
    static let splitPaneRequested = Notification.Name("splitPaneRequested")
    static let newShellRequested = Notification.Name("newShellRequested")
    static let newSessionRequested = Notification.Name("newSessionRequested")
    static let focusNextPaneRequested = Notification.Name("focusNextPaneRequested")
    static let focusPreviousPaneRequested = Notification.Name("focusPreviousPaneRequested")
    static let toggleMaximizePaneRequested = Notification.Name("toggleMaximizePaneRequested")
    static let resetPaneSizesRequested = Notification.Name("resetPaneSizesRequested")
    static let closeTabRequested = Notification.Name("closeTabRequested")
    static let resizePaneLeftRequested = Notification.Name("resizePaneLeftRequested")
    static let resizePaneRightRequested = Notification.Name("resizePaneRightRequested")
    static let focusPaneLeftRequested = Notification.Name("focusPaneLeftRequested")
    static let focusPaneRightRequested = Notification.Name("focusPaneRightRequested")
    static let movePaneLeftRequested = Notification.Name("movePaneLeftRequested")
    static let movePaneRightRequested = Notification.Name("movePaneRightRequested")
    static let chatHistoryRequested = Notification.Name("chatHistoryRequested")
    static let newBrowserRequested = Notification.Name("newBrowserRequested")
    static let openURLInBrowserTab = Notification.Name("openURLInBrowserTab")
    static let fileOpenRequested = Notification.Name("fileOpenRequested")
    static let openPRRequested = Notification.Name("openPRRequested")
    static let prReviewRequested = Notification.Name("prReviewRequested")
    static let viewPRRequested = Notification.Name("viewPRRequested")
    static let viewModeDashboardRequested = Notification.Name("viewModeDashboardRequested")
    static let viewModeTerminalRequested = Notification.Name("viewModeTerminalRequested")
    static let viewModeDiffRequested = Notification.Name("viewModeDiffRequested")
    static let commandPaletteRequested = Notification.Name("commandPaletteRequested")
    static let openRepositoryRequested = Notification.Name("openRepositoryRequested")
    static let toggleSidebarRequested = Notification.Name("toggleSidebarRequested")
    static let findInPageRequested = Notification.Name("findInPageRequested")
}

/// Quit the app when the last window closes.
/// Disable automatic key view loop so Tab/Shift+Tab reach the terminal.
class AppDelegate: NSObject, NSApplicationDelegate {
    var sessionStateManager: SessionStateManager?
    var hookListener: HookEventListener?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Don't auto-terminate during unit tests — the window is hidden but the host process must stay alive
        let isUnitTesting = NSClassFromString("XCTestCase") != nil
            && ProcessInfo.processInfo.environment["TEMPEST_TEST_REPO"] == nil
        return !isUnitTesting
    }

    func applicationWillTerminate(_ notification: Notification) {
        sessionStateManager?.saveCurrentState()
        hookListener?.stop()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isUnitTesting = NSClassFromString("XCTestCase") != nil
            && ProcessInfo.processInfo.environment["TEMPEST_TEST_REPO"] == nil

        for window in NSApp.windows {
            // Disable the automatic key view loop on all windows.
            // Without this, macOS intercepts Shift+Tab for focus navigation
            // before the terminal view can see it.
            window.autorecalculatesKeyViewLoop = false
            window.setFrameAutosaveName("TempestMainWindow")

            // Make the sidebar flush with the window edges
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none

            // Hide windows during unit tests — they only need the host process
            if isUnitTesting {
                window.orderOut(nil)
            }
        }

    }

    func applicationDidBecomeActive(_ notification: Notification) {
        for window in NSApp.windows {
            window.autorecalculatesKeyViewLoop = false
        }
    }
}

@main
struct TempestApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var manager = WorkspaceManager()
    @State private var sessionStateManager = SessionStateManager()
    @State private var hookListener = HookEventListener(socketPath: HookSettingsBuilder.socketPath)
    @State private var activityTracker = SessionActivityTracker()
    @State private var showOnboarding = false
    @State private var historyStore: HistoryStore?
    @State private var usageService = UsageService()

    private static let isUnitTesting: Bool = {
        NSClassFromString("XCTestCase") != nil
            && ProcessInfo.processInfo.environment["TEMPEST_TEST_REPO"] == nil
    }()

    var body: some Scene {
        Window("Tempest", id: "main") {
            if Self.isUnitTesting {
                // Don't show UI when running unit tests — they only need the host process
                Color.clear.frame(width: 0, height: 0)
            } else {
                ContentView(manager: manager, activityTracker: activityTracker)
                .environment(\.historyStore, historyStore)
                .environment(\.usageService, usageService)
                .sheet(isPresented: $showOnboarding) {
                    OnboardingSheet(manager: manager) {
                        showOnboarding = false
                        openRepository()
                    }
                }
                .task {
                    manager.loadConfig()
                    if !FileManager.default.fileExists(atPath: AppConfig.configFileURL.path) {
                        showOnboarding = true
                    }
                    if let testRepo = ProcessInfo.processInfo.environment["TEMPEST_TEST_REPO"] {
                        await manager.addRepoIfExists(atPath: testRepo)
                    }
                    await manager.loadRepos()
                    manager.loadRepoSettings()
                    manager.loadSidebarCache()
                    manager.loadSessionState(from: sessionStateManager)

                    let store = HistoryStore()
                    historyStore = store
                    Task.detached {
                        await store.refresh()
                        await MainActor.run { store.startWatching() }
                    }

                    sessionStateManager.stateProvider = { [manager] in
                        var workspaceStates: [String: WorkspacePaneState] = [:]
                        for (path, node) in manager.paneStates {
                            let snapshot = SessionStateManager.snapshot(node: node, workspacePath: path)
                            workspaceStates[path] = WorkspacePaneState(workspacePath: path, paneTree: snapshot)
                        }
                        let selectedPath = manager.selectedWorkspace?.path.path
                        return SessionState(
                            version: 1,
                            savedAt: Date(),
                            selectedWorkspacePath: selectedPath,
                            workspaces: workspaceStates
                        )
                    }
                    sessionStateManager.startAutoSave()

                    // Save on system sleep
                    NSWorkspace.shared.notificationCenter.addObserver(
                        forName: NSWorkspace.willSleepNotification,
                        object: nil,
                        queue: .main
                    ) { _ in
                        sessionStateManager.saveCurrentState()
                    }

                    // Start hook event listener for activity tracking
                    do {
                        try hookListener.start { [activityTracker] event in
                            activityTracker.handleEvent(event)
                        }
                        activityTracker.startCleanupTimer()
                    } catch {
                        print("Warning: HookEventListener failed to start: \(error)")
                    }

                    // Connect to AppDelegate for save-on-quit and cleanup
                    appDelegate.sessionStateManager = sessionStateManager
                    appDelegate.hookListener = hookListener
                }
                .onReceive(NotificationCenter.default.publisher(for: .openRepositoryRequested)) { _ in
                    openRepository()
                }
            }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open Repository...") {
                    openRepository()
                }
                .keyboardShortcut("o")

                Button("New Workspace...") {
                    NotificationCenter.default.post(name: .newWorkspaceRequested, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }

            // Replace the default Close Window (⌘W) to close the active tab instead
            CommandGroup(replacing: .saveItem) {
                Button("Close Tab") {
                    NotificationCenter.default.post(name: .closeTabRequested, object: nil)
                }
                .keyboardShortcut("w")
            }

            CommandGroup(after: .textEditing) {
                Button("Find in Page") {
                    NotificationCenter.default.post(name: .findInPageRequested, object: nil)
                }
                .keyboardShortcut("f")

                Button("Command Palette") {
                    NotificationCenter.default.post(name: .commandPaletteRequested, object: nil)
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Divider()

                Button("New Claude Tab") {
                    NotificationCenter.default.post(name: .newSessionRequested, object: nil)
                }
                .keyboardShortcut("t")

                Button("New Shell Tab") {
                    NotificationCenter.default.post(name: .newShellRequested, object: nil)
                }
                .keyboardShortcut(.return, modifiers: .command)

                Button("Chat History") {
                    NotificationCenter.default.post(name: .chatHistoryRequested, object: nil)
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])

                Button("New Browser Tab") {
                    NotificationCenter.default.post(name: .newBrowserRequested, object: nil)
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                Button("Open File") {
                    NotificationCenter.default.post(name: .fileOpenRequested, object: nil)
                }
                .keyboardShortcut("p")

                Button("Open PR") {
                    NotificationCenter.default.post(name: .openPRRequested, object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command, .option])

                Button("View PR in Browser") {
                    NotificationCenter.default.post(name: .viewPRRequested, object: nil)
                }

                Button("PR Review") {
                    NotificationCenter.default.post(name: .prReviewRequested, object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Button("Split Pane") {
                    NotificationCenter.default.post(name: .splitPaneRequested, object: nil)
                }
                .keyboardShortcut("d")

                Button("Focus Next Pane") {
                    NotificationCenter.default.post(name: .focusNextPaneRequested, object: nil)
                }
                .keyboardShortcut("]")

                Button("Focus Previous Pane") {
                    NotificationCenter.default.post(name: .focusPreviousPaneRequested, object: nil)
                }
                .keyboardShortcut("[")

                Button("Focus Pane Left") {
                    NotificationCenter.default.post(name: .focusPaneLeftRequested, object: nil)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

                Button("Focus Pane Right") {
                    NotificationCenter.default.post(name: .focusPaneRightRequested, object: nil)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])

                Divider()

                Button("Toggle Maximize Pane") {
                    NotificationCenter.default.post(name: .toggleMaximizePaneRequested, object: nil)
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])

                Button("Reset Pane Sizes") {
                    NotificationCenter.default.post(name: .resetPaneSizesRequested, object: nil)
                }
                .keyboardShortcut("=", modifiers: [.command, .shift])

                Button("Resize Pane Left") {
                    NotificationCenter.default.post(name: .resizePaneLeftRequested, object: nil)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .control])

                Button("Resize Pane Right") {
                    NotificationCenter.default.post(name: .resizePaneRightRequested, object: nil)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .control])

                Button("Move Pane Left") {
                    NotificationCenter.default.post(name: .movePaneLeftRequested, object: nil)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])

                Button("Move Pane Right") {
                    NotificationCenter.default.post(name: .movePaneRightRequested, object: nil)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
            }

            CommandGroup(before: .sidebar) {
                Button("Dashboard") {
                    NotificationCenter.default.post(name: .viewModeDashboardRequested, object: nil)
                }
                .keyboardShortcut("1", modifiers: [.command, .shift])

                Button("Terminal") {
                    NotificationCenter.default.post(name: .viewModeTerminalRequested, object: nil)
                }
                .keyboardShortcut("2", modifiers: [.command, .shift])

                Button("Diff View") {
                    NotificationCenter.default.post(name: .viewModeDiffRequested, object: nil)
                }
                .keyboardShortcut("3", modifiers: [.command, .shift])

                Divider()
            }

            CommandGroup(after: .sidebar) {
                Button("Toggle Sidebar") {
                    NotificationCenter.default.post(name: .toggleSidebarRequested, object: nil)
                }
                .keyboardShortcut("\\")

                Divider()

                ForEach(1...9, id: \.self) { digit in
                    Button("Workspace \(digit)") {
                        let index = digit - 1
                        let allWorkspaces = manager.workspaces
                        if index < allWorkspaces.count {
                            manager.selectedWorkspaceID = allWorkspaces[index].id
                        }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(digit)")), modifiers: .command)
                }
            }
        }
    }

    private func openRepository() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Select a repository directory"

        if panel.runModal() == .OK, let url = panel.url {
            Task {
                do {
                    try await manager.addRepo(at: url)
                } catch {
                    manager.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
