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
        .onAppear {
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.modifierFlags.contains(.command),
                      let chars = event.characters,
                      let digit = chars.first?.wholeNumberValue,
                      digit >= 1 && digit <= 9 else {
                    return event
                }
                let index = digit - 1
                let allWorkspaces = manager.workspaces
                if index < allWorkspaces.count {
                    manager.selectedWorkspaceID = allWorkspaces[index].id
                }
                return nil
            }
        }
    }
}
