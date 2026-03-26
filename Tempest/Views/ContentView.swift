import SwiftUI

struct ContentView: View {
    @State var manager: WorkspaceManager
    let activityTracker: SessionActivityTracker
    @State private var sidebarWidth: CGFloat = 240
    @State private var isSidebarVisible = true
    @State private var isDraggingSidebar = false

    private let minSidebarWidth: CGFloat = 180
    private let maxSidebarWidth: CGFloat = 400

    var body: some View {
        HStack(spacing: 0) {
            if isSidebarVisible {
                SidebarView(manager: manager)
                    .frame(width: sidebarWidth)

                // Draggable divider
                Rectangle()
                    .fill(isDraggingSidebar ? Color.accentColor.opacity(0.5) : Color.white.opacity(0.08))
                    .frame(width: 1)
                    .contentShape(Rectangle().inset(by: -3))
                    .onHover { hovering in
                        if hovering {
                            NSCursor.resizeLeftRight.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                isDraggingSidebar = true
                                let newWidth = sidebarWidth + value.translation.width
                                sidebarWidth = min(max(newWidth, minSidebarWidth), maxSidebarWidth)
                            }
                            .onEnded { _ in
                                isDraggingSidebar = false
                            }
                    )
            }

            // Detail area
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
        .onReceive(NotificationCenter.default.publisher(for: .toggleSidebarRequested)) { _ in
            withAnimation(.easeInOut(duration: 0.2)) {
                isSidebarVisible.toggle()
            }
        }
    }
}
