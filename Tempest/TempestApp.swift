import SwiftUI

extension Notification.Name {
    static let newWorkspaceRequested = Notification.Name("newWorkspaceRequested")
}

/// Quit the app when the last window closes.
class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct TempestApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var manager = WorkspaceManager()
    @State private var showOnboarding = false

    var body: some Scene {
        WindowGroup {
            ContentView(manager: manager)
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

            CommandGroup(after: .sidebar) {
                Button("Toggle Sidebar") {
                    NSApp.keyWindow?.firstResponder?.tryToPerform(
                        #selector(NSSplitViewController.toggleSidebar(_:)), with: nil
                    )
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
