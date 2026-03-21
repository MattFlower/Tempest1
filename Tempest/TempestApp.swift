import SwiftUI

@main
struct TempestApp: App {
    @State private var manager = WorkspaceManager()

    var body: some Scene {
        WindowGroup {
            ContentView(manager: manager)
                .task {
                    manager.loadConfig()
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
