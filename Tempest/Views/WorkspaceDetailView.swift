import SwiftUI

struct WorkspaceDetailView: View {
    let workspace: TempestWorkspace
    var manager: WorkspaceManager

    var body: some View {
        Text("Workspace: \(workspace.name)")
    }
}
