import SwiftUI

struct RepoHeaderRow: View {
    let repo: SourceRepo
    var onToggleExpansion: () -> Void
    var onSettings: () -> Void

    var body: some View {
        HStack {
            Button(action: onToggleExpansion) {
                Text(repo.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

            Spacer()

            Button(action: onSettings) {
                Image(systemName: "gearshape")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Repository settings")

            Button(action: onToggleExpansion) {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(repo.isExpanded ? 90 : 0))
                    .animation(.easeInOut(duration: 0.15), value: repo.isExpanded)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
        }
    }
}
