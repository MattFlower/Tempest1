import Foundation

extension Date {
    var timeAgoShort: String {
        let seconds = Int(-timeIntervalSinceNow)
        switch seconds {
        case ..<60:
            return "just now"
        case 60..<3600:
            return "\(seconds / 60)m ago"
        case 3600..<86400:
            return "\(seconds / 3600)h ago"
        case 86400..<2_592_000:
            return "\(seconds / 86400)d ago"
        default:
            return "\(seconds / 2_592_000)mo ago"
        }
    }
}
