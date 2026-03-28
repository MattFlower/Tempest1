import SwiftUI

struct DashboardHeaderView: View {
    let monitor: PRMonitorState?
    let onCheckNow: () -> Void

    var body: some View {
        if let monitor {
            HStack {
                HStack(spacing: 8) {
                    Text("PR #\(monitor.prNumber)")
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                    Text(monitor.repo)
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                HStack(spacing: 12) {
                    Text("Last checked: \(monitor.lastPoll, style: .relative) ago")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Button("Check Now", action: onCheckNow)
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }
}
