import SwiftUI

/// Protocol for diff rendering implementations. Uses a generic factory pattern
/// since SwiftUI views are value types with associated Body types.
protocol DiffRendering: Sendable {
    associatedtype RenderedView: View
    @MainActor func makeView(fileDiff: FileDiff, rawDiff: String, displayMode: DiffDisplayMode, onOpenAtLine: ((Int?) -> Void)?) -> RenderedView
}

/// Delegate for bidirectional communication between the diff renderer and the app.
/// Reserved for future features like highlight-and-ask. Not wired up in v1.
protocol DiffRenderingDelegate: AnyObject {
    func diffRenderer(didSelectLines range: ClosedRange<Int>, in filePath: String)
}
