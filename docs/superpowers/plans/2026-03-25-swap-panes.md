# Move Pane Left/Right Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add "Move Pane Left" and "Move Pane Right" commands to swap the focused pane with its visual neighbor.

**Architecture:** Pure function `swappingPanes` on `PaneNode` swaps two leaf panes by ID without touching tree structure. Controller function `moveFocusedPane` uses `allPanes` to find the visual neighbor and calls `swappingPanes`. Wired via notifications, menu shortcuts (⌘⇧←/→), and command palette.

**Tech Stack:** Swift, SwiftUI, XCTest

---

### Task 1: Write tests for `swappingPanes`

**Files:**
- Modify: `TempestTests/Models/PaneNodeTests.swift`

Tests use the existing `makePane()` helper and follow the same patterns as `testAddingPaneToSplitAddsSibling`, etc.

- [ ] **Step 1: Write test — swap two siblings in a flat split**

Add to `PaneNodeTests.swift` after the `// MARK: - withRatios` tests section (after line 351):

```swift
// MARK: - swappingPanes

func testSwappingTwoSiblingsInFlatSplit() {
    let pane1 = makePane()
    let pane2 = makePane()
    let pane3 = makePane()
    let node = PaneNode.split(
        id: UUID(),
        children: [.leaf(pane1), .leaf(pane2), .leaf(pane3)],
        ratios: [0.3, 0.4, 0.3]
    )

    let result = node.swappingPanes(pane1.id, pane2.id)

    let panes = result.allPanes
    XCTAssertEqual(panes.count, 3)
    XCTAssertEqual(panes[0].id, pane2.id)
    XCTAssertEqual(panes[1].id, pane1.id)
    XCTAssertEqual(panes[2].id, pane3.id)
    // Ratios unchanged
    if case .split(_, _, let ratios) = result {
        XCTAssertEqual(ratios, [0.3, 0.4, 0.3])
    } else {
        XCTFail("Expected split node")
    }
}
```

- [ ] **Step 2: Write test — swap across nested splits**

```swift
func testSwappingAcrossNestedSplits() {
    let pane1 = makePane()
    let pane2 = makePane()
    let pane3 = makePane()
    let innerSplit = PaneNode.split(
        id: UUID(),
        children: [.leaf(pane2), .leaf(pane3)],
        ratios: [0.5, 0.5]
    )
    let node = PaneNode.split(
        id: UUID(),
        children: [.leaf(pane1), innerSplit],
        ratios: [0.4, 0.6]
    )

    let result = node.swappingPanes(pane1.id, pane2.id)

    let panes = result.allPanes
    XCTAssertEqual(panes.count, 3)
    XCTAssertEqual(panes[0].id, pane2.id)
    XCTAssertEqual(panes[1].id, pane1.id)
    XCTAssertEqual(panes[2].id, pane3.id)
    // Outer ratios preserved
    if case .split(_, _, let outerRatios) = result {
        XCTAssertEqual(outerRatios, [0.4, 0.6])
    } else {
        XCTFail("Expected outer split node")
    }
}
```

- [ ] **Step 3: Write test — swap same ID returns unchanged**

```swift
func testSwappingSameIDReturnsUnchanged() {
    let pane1 = makePane()
    let pane2 = makePane()
    let node = PaneNode.split(
        id: UUID(),
        children: [.leaf(pane1), .leaf(pane2)],
        ratios: [0.5, 0.5]
    )

    let result = node.swappingPanes(pane1.id, pane1.id)

    let panes = result.allPanes
    XCTAssertEqual(panes[0].id, pane1.id)
    XCTAssertEqual(panes[1].id, pane2.id)
}
```

- [ ] **Step 4: Write test — swap with nonexistent ID returns unchanged**

```swift
func testSwappingWithNonexistentIDReturnsUnchanged() {
    let pane1 = makePane()
    let pane2 = makePane()
    let node = PaneNode.split(
        id: UUID(),
        children: [.leaf(pane1), .leaf(pane2)],
        ratios: [0.5, 0.5]
    )

    let result = node.swappingPanes(pane1.id, UUID())

    let panes = result.allPanes
    XCTAssertEqual(panes[0].id, pane1.id)
    XCTAssertEqual(panes[1].id, pane2.id)
}
```

- [ ] **Step 5: Write test — single leaf returns unchanged**

```swift
func testSwappingOnSingleLeafReturnsUnchanged() {
    let pane = makePane()
    let node = PaneNode.leaf(pane)

    let result = node.swappingPanes(pane.id, UUID())

    if case .leaf(let p) = result {
        XCTAssertEqual(p.id, pane.id)
    } else {
        XCTFail("Expected leaf node unchanged")
    }
}
```

- [ ] **Step 6: Verify tests fail to compile**

Run:
```bash
xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/PaneNodeTests 2>&1 | tail -20
```

Expected: Compilation errors — `swappingPanes` does not exist yet.

- [ ] **Step 7: Commit**

```bash
jj describe -m "Add failing tests for PaneNode.swappingPanes"
jj new
```

---

### Task 2: Implement `swappingPanes` on `PaneNode`

**Files:**
- Modify: `Tempest/Models/PaneNode.swift:108-272` (Tree Mutation extension)

- [ ] **Step 1: Add `swappingPanes` method**

Add to the `// MARK: - Tree Mutation (Immutable)` extension in `PaneNode.swift`, after the `withRatios` method (after line 272):

```swift
/// Swap two leaf panes by ID. Tree structure and ratios are preserved.
func swappingPanes(_ id1: UUID, _ id2: UUID) -> PaneNode {
    guard id1 != id2,
          let pane1 = findPane(id: id1),
          let pane2 = findPane(id: id2) else {
        return self
    }
    return replacingLeaf(id: id1, with: pane2)
        .replacingLeaf(id: id2, with: pane1)
}

/// Replace the Pane at a leaf node matching `id` with a different Pane.
private func replacingLeaf(id: UUID, with replacement: Pane) -> PaneNode {
    switch self {
    case .leaf(let pane):
        return pane.id == id ? .leaf(replacement) : self
    case .split(let splitID, let children, let ratios):
        let updatedChildren = children.map { $0.replacingLeaf(id: id, with: replacement) }
        return .split(id: splitID, children: updatedChildren, ratios: ratios)
    }
}
```

Note: `replacingLeaf` is `private` — it's a helper for `swappingPanes` only. It replaces the `Pane` value at a leaf while preserving the tree shape. The two-pass approach (replace id1 with pane2, then replace id2 with pane1) is safe because the IDs are distinct (guarded above) and each pass only matches one leaf.

- [ ] **Step 2: Run the tests**

Run:
```bash
xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/PaneNodeTests 2>&1 | tail -20
```

Expected: All `swappingPanes` tests pass. All existing tests still pass.

- [ ] **Step 3: Commit**

```bash
jj describe -m "Implement PaneNode.swappingPanes for pane reordering"
jj new
```

---

### Task 3: Add `moveFocusedPane` controller function

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift:775-798` (after `resizeFocused`)

- [ ] **Step 1: Add `moveFocusedPane(direction:)`**

Add after the `resizeFocused(direction:)` function (after line 798):

```swift
private func moveFocusedPane(direction: SplitDirection) {
    guard let node = rootNode else { return }
    guard let focusedID = focusedPaneID else { return }

    let panes = node.allPanes
    guard let idx = panes.firstIndex(where: { $0.id == focusedID }) else { return }

    let neighborIdx = direction == .left ? idx - 1 : idx + 1
    guard neighborIdx >= 0, neighborIdx < panes.count else { return }

    rootNode = node.swappingPanes(focusedID, panes[neighborIdx].id)
    syncPaneStateToManager()
}
```

- [ ] **Step 2: Verify project compiles**

Run:
```bash
xcodebuild build -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -5
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
jj describe -m "Add moveFocusedPane controller function"
jj new
```

---

### Task 4: Wire up notifications, shortcuts, and command palette

**Files:**
- Modify: `Tempest/TempestApp.swift:3-26` (notification names)
- Modify: `Tempest/TempestApp.swift:255-263` (menu items, after "Resize Pane Right")
- Modify: `Tempest/Views/WorkspaceDetailView.swift:173-180` (notification receivers, after focusPaneRight)
- Modify: `Tempest/Views/WorkspaceDetailView.swift:883-889` (palette commands, after resizePaneRight)

- [ ] **Step 1: Add notification names**

In `TempestApp.swift`, add two new notification names in the `Notification.Name` extension (after the existing `focusPaneRightRequested` on line 16):

```swift
static let movePaneLeftRequested = Notification.Name("movePaneLeftRequested")
static let movePaneRightRequested = Notification.Name("movePaneRightRequested")
```

- [ ] **Step 2: Add menu items with keyboard shortcuts**

In `TempestApp.swift`, add after the "Resize Pane Right" button (after line 263):

```swift
Button("Move Pane Left") {
    NotificationCenter.default.post(name: .movePaneLeftRequested, object: nil)
}
.keyboardShortcut(.leftArrow, modifiers: [.command, .shift])

Button("Move Pane Right") {
    NotificationCenter.default.post(name: .movePaneRightRequested, object: nil)
}
.keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
```

- [ ] **Step 3: Add notification receivers**

In `WorkspaceDetailView.swift`, add after the `.onReceive` for `.focusPaneRightRequested` (after line 180):

```swift
.onReceive(NotificationCenter.default.publisher(for: .movePaneLeftRequested)) { _ in
    guard isSelected else { return }
    moveFocusedPane(direction: .left)
}
.onReceive(NotificationCenter.default.publisher(for: .movePaneRightRequested)) { _ in
    guard isSelected else { return }
    moveFocusedPane(direction: .right)
}
```

- [ ] **Step 4: Add command palette entries**

In `WorkspaceDetailView.swift`, add after the "Resize Pane Right" command (after line 889):

```swift
commands.append(PaletteCommand(id: "movePaneLeft", label: "Move Pane Left", shortcutHint: "⌘⇧←") { _ in
    moveFocusedPane(direction: .left)
})

commands.append(PaletteCommand(id: "movePaneRight", label: "Move Pane Right", shortcutHint: "⌘⇧→") { _ in
    moveFocusedPane(direction: .right)
})
```

- [ ] **Step 5: Build and run all tests**

Run:
```bash
xcodebuild test -project Tempest.xcodeproj -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20
```

Expected: BUILD SUCCEEDED, all tests pass.

- [ ] **Step 6: Commit**

```bash
jj describe -m "Wire up Move Pane Left/Right notifications, shortcuts, and palette commands"
jj new
```
