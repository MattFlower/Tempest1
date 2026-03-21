import SwiftUI

struct ContentView: View {
    @State var manager: WorkspaceManager

    var body: some View {
        NavigationSplitView {
            SidebarView(manager: manager)
        } detail: {
            if let workspace = manager.selectedWorkspace {
                WorkspaceDetailView(workspace: workspace, manager: manager)
            } else {
                ContentUnavailableView(
                    "No Workspace Selected",
                    systemImage: "terminal",
                    description: Text("Select a workspace from the sidebar or create a new one.")
                )
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .accessibilityIdentifier("main-split-view")
    }
}
