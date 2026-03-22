import SwiftUI

struct PaneTreeView: View {
    let node: PaneNode
    let focusedPaneID: UUID?
    let isMaximized: Bool
    let maximizedPaneID: UUID?

    let onSelectTab: (UUID, UUID) -> Void
    let onCloseTab: (UUID, UUID) -> Void
    let onAddShell: (UUID) -> Void
    let onFocusPane: (UUID) -> Void
    let onStartNewSession: (UUID) -> Void
    let onDividerDrag: (Int, CGFloat) -> Void
    let onDividerDragEnd: () -> Void

    var body: some View {
        switch node {
        case .leaf(let pane):
            if isMaximized && maximizedPaneID != pane.id {
                EmptyView()
            } else {
                PaneView(
                    pane: pane,
                    isFocused: pane.id == focusedPaneID,
                    isMaximized: isMaximized && maximizedPaneID == pane.id,
                    onSelectTab: { tabID in onSelectTab(pane.id, tabID) },
                    onCloseTab: { tabID in onCloseTab(pane.id, tabID) },
                    onAddShell: { onAddShell(pane.id) },
                    onFocus: { onFocusPane(pane.id) },
                    onStartNewSession: { onStartNewSession(pane.id) }
                )
            }

        case .split(_, let children, let ratios):
            if isMaximized, let maxID = maximizedPaneID {
                if let matchingChild = children.first(where: { $0.allPanes.contains { $0.id == maxID } }) {
                    PaneTreeView(
                        node: matchingChild,
                        focusedPaneID: focusedPaneID,
                        isMaximized: isMaximized,
                        maximizedPaneID: maximizedPaneID,
                        onSelectTab: onSelectTab,
                        onCloseTab: onCloseTab,
                        onAddShell: onAddShell,
                        onFocusPane: onFocusPane,
                        onStartNewSession: onStartNewSession,
                        onDividerDrag: onDividerDrag,
                        onDividerDragEnd: onDividerDragEnd
                    )
                }
            } else {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                            PaneTreeView(
                                node: child,
                                focusedPaneID: focusedPaneID,
                                isMaximized: isMaximized,
                                maximizedPaneID: maximizedPaneID,
                                onSelectTab: onSelectTab,
                                onCloseTab: onCloseTab,
                                onAddShell: onAddShell,
                                onFocusPane: onFocusPane,
                                onStartNewSession: onStartNewSession,
                                onDividerDrag: onDividerDrag,
                                onDividerDragEnd: onDividerDragEnd
                            )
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
    }
}
