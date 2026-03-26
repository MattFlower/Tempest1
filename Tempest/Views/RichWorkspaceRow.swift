import SwiftUI

struct RichWorkspaceRow: View {
    let workspace: TempestWorkspace
    let sidebarInfo: WorkspaceSidebarInfo?
    let shortcutIndex: Int?
    var onRefreshDiffStats: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Line 1: branch icon + name + diff stats pill
            HStack {
                Image(systemName: "arrow.triangle.branch")
                    .font(.caption)
                    .frame(width: 14, alignment: .center)
                    .foregroundStyle(.secondary)
                Text(workspace.name)
                    .font(.system(.body, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                if let stats = sidebarInfo?.diffStats, !stats.isEmpty {
                    DiffStatsPill(stats: stats, onTap: onRefreshDiffStats)
                }
            }

            // Line 2: status dot + bookmark name · status + shortcut hint
            HStack(spacing: 4) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6, height: 6)
                    .opacity(workspace.status == .idle ? 0.4 : 1.0)
                secondaryInfoText
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if let index = shortcutIndex {
                    Text("\u{2318}\(index)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.leading, 22)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var secondaryInfoText: some View {
        let parts: [String] = [
            sidebarInfo?.bookmarkName,
            statusLabel
        ].compactMap { $0 }

        Text(parts.joined(separator: " \u{00B7} "))
    }

    private var statusLabel: String? {
        switch workspace.status {
        case .idle: return workspace.createdAt.timeAgoShort
        case .working: return "Working..."
        case .needsInput: return "Needs input"
        case .exited: return "Exited"
        case .error(let msg): return "Error: \(msg)"
        }
    }

    private var statusDotColor: Color {
        switch workspace.status {
        case .working: return .green
        case .needsInput: return .red
        case .exited: return .yellow
        case .error: return .red
        case .idle: return .gray
        }
    }
}
