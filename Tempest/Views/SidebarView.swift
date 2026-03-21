import SwiftUI

struct SidebarView: View {
    var manager: WorkspaceManager

    var body: some View {
        List {
            Text("Sidebar placeholder")
        }
        .listStyle(.sidebar)
        .navigationTitle("Tempest")
    }
}
