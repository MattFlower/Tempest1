import SwiftUI

struct ContentView: View {
    @State var manager: WorkspaceManager
    let activityTracker: SessionActivityTracker

    var body: some View {
        NavigationSplitView {
            SidebarView(manager: manager)
        } detail: {
            VStack(spacing: 0) {
                ZStack {
                    // Keep all workspace views with active sessions alive so terminals
                    // survive workspace switching. Inactive views are hidden but not destroyed.
                    ForEach(manager.workspaces) { workspace in
                        let isSelected = workspace.id == manager.selectedWorkspaceID
                        let hasState = manager.paneStates[workspace.path.path] != nil
                        if isSelected || hasState {
                            WorkspaceDetailView(workspace: workspace, manager: manager, activityTracker: activityTracker)
                                .id(workspace.id)
                                .opacity(isSelected ? 1 : 0)
                                .allowsHitTesting(isSelected)
                        }
                    }

                    if manager.selectedWorkspaceID == nil {
                        ContentUnavailableView(
                            "No Workspace Selected",
                            systemImage: "terminal",
                            description: Text("Select a workspace from the sidebar or create a new one.")
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                UsageFooterView(workspacePath: manager.selectedWorkspace?.path.path)
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .accessibilityIdentifier("main-split-view")
    }
}
