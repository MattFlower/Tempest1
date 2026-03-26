import SwiftUI

struct RepoHeaderRow: View {
    let repo: SourceRepo
    var onToggleExpansion: () -> Void

    var body: some View {
        Button(action: onToggleExpansion) {
            HStack {
                Text(repo.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(repo.isExpanded ? 90 : 0))
                    .animation(.easeInOut(duration: 0.15), value: repo.isExpanded)
                    .padding(.trailing, 8)
            }
        }
        .buttonStyle(.plain)
    }
}
