import Foundation
import GhosttyTerminal

enum PaneTabKind {
    case claude
    case shell
    case historyViewer
}

struct PaneTab: Identifiable {
    let id: UUID
    let terminalState: TerminalViewState?  // nil only in unit tests
    let kind: PaneTabKind
    let label: String
    var isAlive: Bool
    var processID: pid_t?

    init(id: UUID = UUID(), terminalState: TerminalViewState? = nil, kind: PaneTabKind, label: String, isAlive: Bool = true, processID: pid_t? = nil) {
        self.id = id
        self.terminalState = terminalState
        self.kind = kind
        self.label = label
        self.isAlive = isAlive
        self.processID = processID
    }
}

struct Pane: Identifiable {
    let id: UUID
    var tabs: [PaneTab]
    var selectedTabID: UUID?

    init(id: UUID = UUID(), tabs: [PaneTab] = [], selectedTabID: UUID? = nil) {
        self.id = id
        self.tabs = tabs
        self.selectedTabID = selectedTabID
    }

    var selectedTab: PaneTab? {
        tabs.first { $0.id == selectedTabID }
    }

    var hasLiveClaudeTab: Bool {
        tabs.contains { $0.kind == .claude && $0.isAlive }
    }

    var hasAnyClaudeTab: Bool {
        tabs.contains { $0.kind == .claude }
    }
}

indirect enum PaneNode: Identifiable {
    case leaf(Pane)
    case split(id: UUID, children: [PaneNode], ratios: [CGFloat])

    var id: UUID {
        switch self {
        case .leaf(let pane): return pane.id
        case .split(let id, _, _): return id
        }
    }
}

// MARK: - Tree Traversal

extension PaneNode {

    /// Returns all leaf panes in tree order (left to right).
    var allPanes: [Pane] {
        switch self {
        case .leaf(let pane):
            return [pane]
        case .split(_, let children, _):
            return children.flatMap { $0.allPanes }
        }
    }

    /// Find a pane by ID.
    func findPane(id: UUID) -> Pane? {
        switch self {
        case .leaf(let pane):
            return pane.id == id ? pane : nil
        case .split(_, let children, _):
            for child in children {
                if let found = child.findPane(id: id) {
                    return found
                }
            }
            return nil
        }
    }
}

// MARK: - Tree Mutation (Immutable)

extension PaneNode {

    /// Add a new pane to the right of the specified pane.
    /// If root is a leaf, wraps into a split. If root is a split, inserts as sibling.
    /// Resets ratios to equal distribution.
    func addingPane(_ newPane: Pane, after afterPaneID: UUID) -> PaneNode {
        switch self {
        case .leaf(let pane):
            if pane.id == afterPaneID {
                let count = 2
                let ratio = CGFloat(1.0) / CGFloat(count)
                return .split(
                    id: UUID(),
                    children: [.leaf(pane), .leaf(newPane)],
                    ratios: Array(repeating: ratio, count: count)
                )
            }
            return self

        case .split(let splitID, let children, _):
            // Check if the target pane is a direct child
            if let index = children.firstIndex(where: {
                if case .leaf(let p) = $0 { return p.id == afterPaneID }
                return false
            }) {
                var newChildren = children
                newChildren.insert(.leaf(newPane), at: index + 1)
                let count = newChildren.count
                let ratio = CGFloat(1.0) / CGFloat(count)
                return .split(
                    id: splitID,
                    children: newChildren,
                    ratios: Array(repeating: ratio, count: count)
                )
            }

            // Recurse into child splits
            let updatedChildren = children.map { child -> PaneNode in
                child.addingPane(newPane, after: afterPaneID)
            }
            // If any child changed, recalculate ratios
            let changed = zip(children, updatedChildren).contains { old, new in old.id != new.id }
            if changed {
                let count = updatedChildren.count
                let ratio = CGFloat(1.0) / CGFloat(count)
                return .split(
                    id: splitID,
                    children: updatedChildren,
                    ratios: Array(repeating: ratio, count: count)
                )
            }
            return .split(id: splitID, children: updatedChildren, ratios: children.map { _ in CGFloat(1.0) / CGFloat(children.count) })
        }
    }

    /// Remove a pane by ID.
    /// If split has only one child left, collapse to that child.
    /// Returns nil if removing the last pane.
    func removingPane(id: UUID) -> PaneNode? {
        switch self {
        case .leaf(let pane):
            return pane.id == id ? nil : self

        case .split(let splitID, let children, _):
            let filtered = children.compactMap { child -> PaneNode? in
                child.removingPane(id: id)
            }

            if filtered.isEmpty {
                return nil
            } else if filtered.count == 1 {
                return filtered[0]
            } else {
                let count = filtered.count
                let ratio = CGFloat(1.0) / CGFloat(count)
                return .split(
                    id: splitID,
                    children: filtered,
                    ratios: Array(repeating: ratio, count: count)
                )
            }
        }
    }

    /// Update a pane in the tree by applying a transform.
    func updatingPane(id: UUID, transform: (inout Pane) -> Void) -> PaneNode {
        switch self {
        case .leaf(var pane):
            if pane.id == id {
                transform(&pane)
            }
            return .leaf(pane)

        case .split(let splitID, let children, let ratios):
            let updatedChildren = children.map { child in
                child.updatingPane(id: id, transform: transform)
            }
            return .split(id: splitID, children: updatedChildren, ratios: ratios)
        }
    }

    /// Update ratios for a split node.
    func withRatios(_ newRatios: [CGFloat]) -> PaneNode {
        switch self {
        case .leaf:
            return self
        case .split(let id, let children, _):
            return .split(id: id, children: children, ratios: newRatios)
        }
    }
}

// MARK: - Derived Status

extension PaneNode {

    /// Derive workspace status from Claude tabs only:
    /// - `.running` if any live Claude tab
    /// - `.exited` if Claude tabs exist but all dead
    /// - `.idle` if no Claude tabs
    var derivedWorkspaceStatus: WorkspaceStatus {
        let panes = allPanes
        let allTabs = panes.flatMap { $0.tabs }
        let claudeTabs = allTabs.filter { $0.kind == .claude }

        if claudeTabs.isEmpty {
            return .idle
        }

        if claudeTabs.contains(where: { $0.isAlive }) {
            return .running
        }

        return .exited
    }
}
