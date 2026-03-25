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
    let onAddMarkdown: (UUID) -> Void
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
        if isMaximized, let maxID = maximizedPaneID {
            if let matchingChild = children.first(where: { $0.allPanes.contains { $0.id == maxID } }) {
                nodeContent(for: matchingChild)
            }
        } else {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                        nodeContent(for: child)
                            .frame(width: geo.size.width * ratios[index])

                        if index < children.count - 1 {
                            PaneDivider(
                                onDrag: { delta in onDividerDrag(index, delta) },
                                onDragEnd: { onDividerDragEnd() }
                            )
                        }
                    }
                }
            }
        }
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
                onAddMarkdown: { onAddMarkdown(pane.id) },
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
                onAddMarkdown: onAddMarkdown,
                onFocusPane: onFocusPane,
                onStartNewSession: onStartNewSession,
                onDividerDrag: onDividerDrag,
                onDividerDragEnd: onDividerDragEnd
            )
        }
    }
}
