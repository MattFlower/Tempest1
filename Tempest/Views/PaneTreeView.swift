import SwiftUI

struct PaneTreeView: View {
    let node: PaneNode
    let focusedPaneID: UUID?
    let isMaximized: Bool
    let maximizedPaneID: UUID?
    let workspacePath: String?

    let onSelectTab: (UUID, UUID) -> Void
    let onCloseTab: (UUID, UUID) -> Void
    let onAddShell: (UUID) -> Void
    let onAddClaude: (UUID) -> Void
    let onResumeClaude: (UUID) -> Void
    let onAddBrowser: (UUID) -> Void
    let onAddHistory: (UUID) -> Void
    let onFocusPane: (UUID) -> Void
    let onStartNewSession: (UUID) -> Void
    let onDividerDrag: (Int, CGFloat) -> Void
    let onDividerDragEnd: () -> Void

    /// Normalize leaf/split into a uniform children array so the view
    /// hierarchy is always GeometryReader → HStack → ForEach, preventing
    /// SwiftUI from destroying terminal views at the 1↔2 pane boundary.
    private var children: [PaneNode] {
        switch node {
        case .leaf: [node]
        case .split(_, let children, _): children
        }
    }

    private var ratios: [CGFloat] {
        switch node {
        case .leaf: [1.0]
        case .split(_, _, let ratios): ratios
        }
    }

    var body: some View {
        // Always render all children to keep terminal views alive.
        // When maximized, hidden panes use frame(width:0) + opacity(0)
        // instead of being removed from the hierarchy.
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                    let isTarget = isMaximizeTarget(child)
                    let hidden = isMaximized && !isTarget

                    nodeContent(for: child)
                        .frame(width: hidden ? 0 : (isTarget ? geo.size.width : geo.size.width * ratios[index]))
                        .opacity(hidden ? 0 : 1)
                        .allowsHitTesting(!hidden)
                        .clipped()

                    if index < children.count - 1 {
                        PaneDivider(
                            onDrag: { delta in onDividerDrag(index, delta) },
                            onDragEnd: { onDividerDragEnd() }
                        )
                        .frame(width: isMaximized ? 0 : nil)
                        .opacity(isMaximized ? 0 : 1)
                    }
                }
            }
        }
    }

    private func isMaximizeTarget(_ child: PaneNode) -> Bool {
        guard isMaximized, let maxID = maximizedPaneID else { return false }
        return child.allPanes.contains { $0.id == maxID }
    }

    @ViewBuilder
    private func nodeContent(for child: PaneNode) -> some View {
        switch child {
        case .leaf(let pane):
            PaneView(
                pane: pane,
                isFocused: pane.id == focusedPaneID,
                isMaximized: isMaximized && maximizedPaneID == pane.id,
                workspacePath: workspacePath,
                onSelectTab: { tabID in onSelectTab(pane.id, tabID) },
                onCloseTab: { tabID in onCloseTab(pane.id, tabID) },
                onAddShell: { onAddShell(pane.id) },
                onAddClaude: { onAddClaude(pane.id) },
                onResumeClaude: { onResumeClaude(pane.id) },
                onAddBrowser: { onAddBrowser(pane.id) },
                onAddHistory: { onAddHistory(pane.id) },
                onFocus: { onFocusPane(pane.id) },
                onStartNewSession: { onStartNewSession(pane.id) }
            )
        case .split:
            PaneTreeView(
                node: child,
                focusedPaneID: focusedPaneID,
                isMaximized: isMaximized,
                maximizedPaneID: maximizedPaneID,
                workspacePath: workspacePath,
                onSelectTab: onSelectTab,
                onCloseTab: onCloseTab,
                onAddShell: onAddShell,
                onAddClaude: onAddClaude,
                onResumeClaude: onResumeClaude,
                onAddBrowser: onAddBrowser,
                onAddHistory: onAddHistory,
                onFocusPane: onFocusPane,
                onStartNewSession: onStartNewSession,
                onDividerDrag: onDividerDrag,
                onDividerDragEnd: onDividerDragEnd
            )
        }
    }
}
