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
    let onMoveTab: (_ tabID: UUID, _ sourcePaneID: UUID, _ destPaneID: UUID, _ insertionIndex: Int) -> Void
    let onMoveTabToNewPane: (_ tabID: UUID, _ sourcePaneID: UUID, _ targetPaneID: UUID, _ direction: SplitDirection) -> Void

    @State private var targetedZone: Int?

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
                        // Outer edge drop zones (leftmost and rightmost panes only)
                        .overlay(alignment: .leading) {
                            if index == 0 && !hidden {
                                Color.clear
                                    .frame(width: 40)
                                    .dropDestination(for: TabDragData.self) { items, _ in
                                        guard let dragData = items.first,
                                              let paneID = firstPaneID(of: child) else { return false }
                                        onMoveTabToNewPane(dragData.tabID, dragData.sourcePaneID, paneID, .left)
                                        return true
                                    } isTargeted: { targeted in
                                        targetedZone = targeted ? -1 : nil
                                    }
                            }
                        }
                        .overlay(alignment: .trailing) {
                            if index == children.count - 1 && !hidden {
                                Color.clear
                                    .frame(width: 40)
                                    .dropDestination(for: TabDragData.self) { items, _ in
                                        guard let dragData = items.first,
                                              let paneID = lastPaneID(of: child) else { return false }
                                        onMoveTabToNewPane(dragData.tabID, dragData.sourcePaneID, paneID, .right)
                                        return true
                                    } isTargeted: { targeted in
                                        targetedZone = targeted ? (children.count - 1) : nil
                                    }
                            }
                        }

                    if index < children.count - 1 {
                        PaneDivider(
                            onDrag: { delta in onDividerDrag(index, delta) },
                            onDragEnd: { onDividerDragEnd() }
                        )
                        .overlay {
                            Color.clear
                                .frame(width: 40)
                                .contentShape(Rectangle())
                                .dropDestination(for: TabDragData.self) { items, _ in
                                    guard let dragData = items.first,
                                          let paneID = lastPaneID(of: child) else { return false }
                                    onMoveTabToNewPane(dragData.tabID, dragData.sourcePaneID, paneID, .right)
                                    return true
                                } isTargeted: { targeted in
                                    targetedZone = targeted ? index : nil
                                }
                        }
                        .frame(width: isMaximized ? 0 : nil)
                        .opacity(isMaximized ? 0 : 1)
                    }
                }
            }
        }
        // Report which pane edges should glow green to the parent view
        .preference(key: GreenEdgePreference.self, value: computeGreenEdges())
    }

    // MARK: - Green Edge Computation

    private func computeGreenEdges() -> Set<GreenEdge> {
        guard let zone = targetedZone else { return [] }
        var edges = Set<GreenEdge>()

        if zone == -1 {
            // Left outer edge
            if let paneID = firstPaneID(of: children[0]) {
                edges.insert(GreenEdge(paneID: paneID, isLeading: true))
            }
        } else if zone == children.count - 1 {
            // Right outer edge
            if let paneID = lastPaneID(of: children[children.count - 1]) {
                edges.insert(GreenEdge(paneID: paneID, isLeading: false))
            }
        } else if zone >= 0 && zone < children.count - 1 {
            // Divider between children[zone] and children[zone + 1]
            if let leftPaneID = lastPaneID(of: children[zone]) {
                edges.insert(GreenEdge(paneID: leftPaneID, isLeading: false))
            }
            if let rightPaneID = firstPaneID(of: children[zone + 1]) {
                edges.insert(GreenEdge(paneID: rightPaneID, isLeading: true))
            }
        }

        return edges
    }

    // MARK: - Helpers

    private func firstPaneID(of child: PaneNode) -> UUID? {
        child.allPanes.first?.id
    }

    private func lastPaneID(of child: PaneNode) -> UUID? {
        child.allPanes.last?.id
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
                onStartNewSession: { onStartNewSession(pane.id) },
                onMoveTab: { tabID, sourcePaneID, insertionIndex in
                    onMoveTab(tabID, sourcePaneID, pane.id, insertionIndex)
                }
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
                onDividerDragEnd: onDividerDragEnd,
                onMoveTab: onMoveTab,
                onMoveTabToNewPane: onMoveTabToNewPane
            )
        }
    }
}
