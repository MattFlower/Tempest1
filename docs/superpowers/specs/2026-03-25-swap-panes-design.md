# Move Pane Left/Right

Add command palette commands and keyboard shortcuts to reorder panes by swapping the focused pane with its visual neighbor.

## Requirements

- Operates on the currently focused pane
- "Move Pane Left" swaps the focused pane with the pane visually to its left; "Move Pane Right" swaps with the right neighbor
- No-op at boundaries (leftmost pane can't move left, rightmost can't move right)
- Works across split boundaries: visual order is determined by `allPanes` (the tree's left-to-right flattening), not by parent split membership
- Focus follows the moved pane
- Tree structure (split nodes, ratios) is preserved — only leaf `Pane` values are swapped
- Keyboard shortcuts: `⌘⇧←` (Move Pane Left), `⌘⇧→` (Move Pane Right)

## Design

### 1. Model: `PaneNode.swappingPanes(_:_:)`

New pure function on `PaneNode` in the "Tree Mutation (Immutable)" extension:

```swift
func swappingPanes(_ id1: UUID, _ id2: UUID) -> PaneNode
```

Traverses the tree and swaps the two leaf `Pane` values found at `id1` and `id2`. The tree structure (split IDs, children layout, ratios) is untouched.

Behavior:
- If `id1 == id2`, returns `self` unchanged
- Collects both panes via `findPane`, then replaces leaf contents in a single traversal
- If either ID is not found, returns `self` unchanged

### 2. Controller: `moveFocusedPane(direction:)`

New private function in `WorkspaceDetailView`:

```swift
private func moveFocusedPane(direction: SplitDirection)
```

Steps:
1. Get flat visual order via `rootNode.allPanes`
2. Find the focused pane's index
3. Compute neighbor index (left: `index - 1`, right: `index + 1`)
4. If out of bounds, return (no-op)
5. Call `rootNode = rootNode.swappingPanes(focusedID, neighborID)`
6. `focusedPaneID` unchanged (pane UUID is stable, only position changes)
7. Call `syncPaneStateToManager()`

### 3. Wiring

Three integration points following existing patterns:

**Notification names** (`TempestApp.swift`):
- `.movePaneLeftRequested`
- `.movePaneRightRequested`

**Menu items + keyboard shortcuts** (`TempestApp.swift`):
- "Move Pane Left" — `⌘⇧←`
- "Move Pane Right" — `⌘⇧→`

**Notification receivers** (`WorkspaceDetailView`):
- `.onReceive` for each notification, calling `moveFocusedPane(direction:)`

**Command palette entries** (`buildCommands()` in `WorkspaceDetailView`):
- `"Move Pane Left"` with hint `"⌘⇧←"`
- `"Move Pane Right"` with hint `"⌘⇧→"`

### 4. Tests

New tests in `PaneNodeTests.swift`:

1. Swap two siblings in a flat split — verify order changes, ratios unchanged
2. Swap across nested splits — verify leaf contents swap, tree structure unchanged
3. Swap same ID — returns unchanged
4. Swap with nonexistent ID — returns unchanged
5. Single leaf — returns unchanged

Boundary no-ops (leftmost can't move left, rightmost can't move right) are enforced by the controller's index bounds check in `moveFocusedPane`, not by `swappingPanes` itself.

## Files Modified

| File | Change |
|------|--------|
| `Tempest/Models/PaneNode.swift` | Add `swappingPanes(_:_:)` |
| `Tempest/Views/WorkspaceDetailView.swift` | Add `moveFocusedPane(direction:)`, notification receivers, palette commands |
| `Tempest/TempestApp.swift` | Add notification names, menu items, keyboard shortcuts |
| `TempestTests/Models/PaneNodeTests.swift` | Add swap tests |
