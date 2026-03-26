import Foundation

struct SourceRepo: Identifiable {
    let id: UUID
    let path: URL
    let name: String
    var isExpanded: Bool = true

    init(path: URL) {
        self.id = UUID()
        self.path = path
        self.name = path.lastPathComponent
    }

    /// Slug derived from path for workspace directory namespacing.
    /// e.g., /Users/me/code/app → "code-app"
    var slug: String {
        let components = path.pathComponents
        let meaningful = components.filter { $0 != "/" }
        let lastTwo = meaningful.suffix(2)
        return lastTwo.joined(separator: "-")
    }
}
