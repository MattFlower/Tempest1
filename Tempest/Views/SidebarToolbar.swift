import SwiftUI

struct SidebarToolbar: View {
    let onAddRepository: () -> Void

    var body: some View {
        HStack {
            Button(action: onAddRepository) {
                Label("Add repository", systemImage: "plus.rectangle")
            }
            .buttonStyle(.plain)
            .help("Add Repository")

            Spacer()

            Button {
                NotificationCenter.default.post(name: .commandPaletteRequested, object: nil)
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
