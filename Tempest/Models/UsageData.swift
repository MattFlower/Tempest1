import Foundation

struct UsageData: Sendable, Equatable {
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let totalCost: Double

    /// Convert a workspace file path to the slug format ccusage uses as project keys.
    /// e.g. "/Users/me/code/project" -> "-Users-me-code-project"
    static func projectSlug(from path: String) -> String {
        path.replacingOccurrences(of: "/", with: "-")
    }

    /// Format a token count for compact display: 288, 4.4K, 12.7M
    static func formatTokens(_ count: Int) -> String {
        switch count {
        case 1_000_000...:
            return String(format: "%.1fM", Double(count) / 1_000_000)
        case 1_000...:
            return String(format: "%.1fK", Double(count) / 1_000)
        default:
            return "\(count)"
        }
    }
}
