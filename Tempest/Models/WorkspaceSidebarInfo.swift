import Foundation

struct WorkspaceSidebarInfo: Equatable, Sendable, Codable {
    var bookmarkName: String?
    var diffStats: DiffStats?
    var fetchedAt: Date
}
