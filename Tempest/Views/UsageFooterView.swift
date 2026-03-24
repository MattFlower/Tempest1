import SwiftUI

struct UsageFooterView: View {
    let workspacePath: String?
    @Environment(\.usageService) private var usageService

    private var projectSlug: String? {
        guard let workspacePath else { return nil }
        return UsageData.projectSlug(from: workspacePath)
    }

    var body: some View {
        HStack(spacing: 12) {
            if let service = usageService {
                if let daily = service.dailyTotals {
                    UsagePill(label: "TODAY", data: daily, costColor: .green)
                }

                if let slug = projectSlug,
                   let project = service.projectBreakdowns[slug] {
                    UsagePill(label: "PROJECT", data: project, costColor: Color(.systemGreen))
                }

                Spacer()

                if let lastUpdated = service.lastUpdated {
                    HStack(spacing: 4) {
                        if service.isStale {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.yellow)
                                .font(.system(size: 9))
                        }
                        Text(relativeTime(from: lastUpdated))
                            .foregroundStyle(.white.opacity(0.25))
                    }
                    .font(.system(size: 10))
                } else {
                    Text("Loading...")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.25))
                }
            } else {
                Text("Usage unavailable")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.25))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private func relativeTime(from date: Date) -> String {
        let seconds = Int(-date.timeIntervalSinceNow)
        switch seconds {
        case ..<60:
            return "Updated just now"
        case 60..<3600:
            let minutes = seconds / 60
            return "Updated \(minutes)m ago"
        default:
            let hours = seconds / 3600
            return "Updated \(hours)h ago"
        }
    }
}

// MARK: - Usage Pill

private struct UsagePill: View {
    let label: String
    let data: UsageData
    let costColor: Color

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))

            HStack(spacing: 8) {
                Text("↓\(UsageData.formatTokens(data.inputTokens))")
                Text("↑\(UsageData.formatTokens(data.outputTokens))")
                Text("⟳\(UsageData.formatTokens(data.cacheReadTokens))")
            }
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.7))

            Text(String(format: "$%.2f", data.totalCost))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(costColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
