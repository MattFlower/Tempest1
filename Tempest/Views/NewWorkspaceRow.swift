import SwiftUI

struct NewWorkspaceRow: View {
    let repo: SourceRepo
    let onNewWorkspace: () -> Void
    let onRefresh: () -> Void
    let onRemoveRepo: () -> Void

    var body: some View {
        HStack {
            Button(action: onNewWorkspace) {
                HStack {
                    Image(systemName: "plus")
                        .font(.caption)
                        .frame(width: 14, alignment: .center)
                        .foregroundStyle(.secondary)
                    Text("New workspace")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Menu {
                Button("New Workspace...") {
                    onNewWorkspace()
                }

                Divider()

                Button("Refresh Workspaces") {
                    onRefresh()
                }

                Button("Open in Finder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: repo.path.path)
                }

                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(repo.path.path, forType: .string)
                }

                Divider()

                Button("Remove Repository", role: .destructive) {
                    onRemoveRepo()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
        }
        .selectionDisabled()
    }
}
