import Foundation

struct DiffStats: Equatable, Sendable, Codable {
    let additions: Int
    let deletions: Int

    var isEmpty: Bool { additions == 0 && deletions == 0 }
}
