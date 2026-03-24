import Foundation

enum WorkspaceViewMode: CaseIterable {
    case dashboard
    case terminal
    case diffView

    var label: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .terminal: return "Terminal"
        case .diffView: return "Diff View"
        }
    }

    var systemImage: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .terminal: return "terminal"
        case .diffView: return "arrow.left.arrow.right"
        }
    }
}
