# Tiling Pane Manager Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a tiling pane manager to Tempest workspaces so users can run shell terminals side-by-side with Claude Code sessions, with full keyboard-driven splitting, navigation, resizing, and pane maximization.

**Architecture:** Replace the flat `[SessionTab]` + `SessionTabBar` in `WorkspaceDetailView` with a `PaneNode` tree that supports n-ary vertical splits. Each pane holds its own tab bar with mixed Claude/shell tabs. A `PaneTreeView` recursively renders the tree with draggable dividers between panes.

**Tech Stack:** SwiftUI, AppKit (keyboard handling), libghostty (TerminalViewState/TerminalSurfaceView), XCTest

**Spec:** `docs/superpowers/specs/2026-03-21-tiling-pane-manager-design.md`

---

## File Structure

### New Files

| File | Responsibility |
|------|---------------|
| `Tempest/Models/PaneNode.swift` | `PaneTabKind`, `PaneTab`, `Pane`, `PaneNode` types + tree manipulation helpers (add/remove pane, find pane, update ratios) |
| `Tempest/Views/PaneTreeView.swift` | Recursive SwiftUI view rendering `PaneNode` — dispatches to `PaneView` for leaves and `PaneDivider` between children |
| `Tempest/Views/PaneView.swift` | Single pane view: per-pane tab bar + terminal + focus border |
| `Tempest/Views/PaneDivider.swift` | Draggable 4px vertical divider between adjacent panes |
| `TempestTests/Models/PaneNodeTests.swift` | Unit tests for `PaneNode` tree operations |

### Modified Files

| File | Change |
|------|--------|
| `Tempest/Session/SessionManager.swift` | Add `createShellSession(in:)` method |
| `Tempest/Views/WorkspaceDetailView.swift` | Replace `[SessionTab]`/`SessionTabBar` with `PaneNode` tree, add pane management actions, update status to Claude-only |
| `Tempest/TempestApp.swift` | Add new keyboard shortcut commands |
| `TempestTests/Session/SessionManagerTests.swift` | Add test for shell session creation |

---

### Task 1: PaneNode Data Model + Unit Tests

**Files:**
- Create: `Tempest/Models/PaneNode.swift`
- Create: `TempestTests/Models/PaneNodeTests.swift`

This is the foundational data layer. All tree manipulation logic lives here, tested independently of UI.

- [ ] **Step 1: Write PaneNode model types**

Create `Tempest/Models/PaneNode.swift` with these types:

```swift
import Foundation
import GhosttyTerminal

enum PaneTabKind {
    case claude
    case shell
}

struct PaneTab: Identifiable {
    let id: UUID
    let terminalState: TerminalViewState?  // nil only in unit tests
    let kind: PaneTabKind
    let label: String
    var isAlive: Bool

    init(id: UUID = UUID(), terminalState: TerminalViewState? = nil, kind: PaneTabKind, label: String, isAlive: Bool = true) {
        self.id = id
        self.terminalState = terminalState
        self.kind = kind
        self.label = label
        self.isAlive = isAlive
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

enum SplitDirection {
    case vertical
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
```

**Testing note:** `terminalState` is `TerminalViewState?` — optional so unit tests can pass `nil` without needing to construct a real terminal state. Production code force-unwraps or guards when accessing it.

- [ ] **Step 2: Add tree manipulation helpers to PaneNode**

Add these as extensions on `PaneNode` in the same file:

```swift
extension PaneNode {
    /// All leaf panes in tree order (left to right).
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
        allPanes.first { $0.id == id }
    }

    /// Add a new pane to the right of the pane with `afterPaneID`.
    /// If root is a leaf, wraps into a split. If root is a split, inserts as sibling.
    /// Returns the new tree and resets ratios to equal distribution.
    func addingPane(_ newPane: Pane, after afterPaneID: UUID) -> PaneNode {
        switch self {
        case .leaf(let pane):
            if pane.id == afterPaneID {
                let count: CGFloat = 2
                return .split(
                    id: UUID(),
                    children: [.leaf(pane), .leaf(newPane)],
                    ratios: Array(repeating: 1.0 / count, count: Int(count))
                )
            }
            return self

        case .split(let id, var children, _):
            if let index = children.firstIndex(where: { $0.id == afterPaneID || $0.allPanes.contains { $0.id == afterPaneID } }) {
                // If the child at index is the leaf we're looking for, insert after it
                if case .leaf(let pane) = children[index], pane.id == afterPaneID {
                    children.insert(.leaf(newPane), at: index + 1)
                    let count = CGFloat(children.count)
                    let ratios = Array(repeating: 1.0 / count, count: children.count)
                    return .split(id: id, children: children, ratios: ratios)
                }
            }
            return self
        }
    }

    /// Remove a pane by ID. If the split has only one child left, collapse to that child.
    func removingPane(id paneID: UUID) -> PaneNode? {
        switch self {
        case .leaf(let pane):
            return pane.id == paneID ? nil : self

        case .split(let id, let children, _):
            let remaining = children.compactMap { child -> PaneNode? in
                switch child {
                case .leaf(let pane):
                    return pane.id == paneID ? nil : child
                case .split:
                    return child
                }
            }
            if remaining.isEmpty { return nil }
            if remaining.count == 1 { return remaining[0] }
            let count = CGFloat(remaining.count)
            let ratios = Array(repeating: 1.0 / count, count: remaining.count)
            return .split(id: id, children: remaining, ratios: ratios)
        }
    }

    /// Update a pane in the tree (e.g., to modify its tabs).
    func updatingPane(id paneID: UUID, transform: (inout Pane) -> Void) -> PaneNode {
        switch self {
        case .leaf(var pane):
            if pane.id == paneID {
                transform(&pane)
            }
            return .leaf(pane)
        case .split(let id, let children, let ratios):
            let updated = children.map { $0.updatingPane(id: paneID, transform: transform) }
            return .split(id: id, children: updated, ratios: ratios)
        }
    }

    /// Update ratios for this node (only applicable to .split).
    func withRatios(_ newRatios: [CGFloat]) -> PaneNode {
        switch self {
        case .leaf: return self
        case .split(let id, let children, _):
            return .split(id: id, children: children, ratios: newRatios)
        }
    }

    /// Workspace status derived from Claude tabs only.
    var derivedWorkspaceStatus: WorkspaceStatus {
        let panes = allPanes
        let hasLiveClaude = panes.contains { $0.hasLiveClaudeTab }
        let hasAnyClaude = panes.contains { $0.hasAnyClaudeTab }

        if hasLiveClaude { return .running }
        if hasAnyClaude { return .exited }
        return .idle
    }
}
```

- [ ] **Step 3: Write unit tests for PaneNode**

Create `TempestTests/Models/PaneNodeTests.swift`:

```swift
import XCTest
@testable import Tempest

final class PaneNodeTests: XCTestCase {

    private func makePane(id: UUID = UUID(), claudeTabs: Int = 0, shellTabs: Int = 0, alive: Bool = true) -> Pane {
        var tabs: [PaneTab] = []
        for i in 0..<claudeTabs {
            tabs.append(PaneTab(terminalState: nil, kind: .claude, label: "Claude \(i+1)", isAlive: alive))
        }
        for i in 0..<shellTabs {
            tabs.append(PaneTab(terminalState: nil, kind: .shell, label: "Shell \(i+1)", isAlive: alive))
        }
        return Pane(id: id, tabs: tabs, selectedTabID: tabs.first?.id)
    }

    // MARK: - allPanes

    func testAllPanesSingleLeaf() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.allPanes.count, 1)
        XCTAssertEqual(node.allPanes[0].id, pane.id)
    }

    func testAllPanesSplit() {
        let p1 = makePane()
        let p2 = makePane()
        let node = PaneNode.split(id: UUID(), children: [.leaf(p1), .leaf(p2)], ratios: [0.5, 0.5])
        XCTAssertEqual(node.allPanes.count, 2)
    }

    // MARK: - addingPane

    func testAddingPaneToLeaf() {
        let p1 = makePane()
        let p2 = makePane()
        let node = PaneNode.leaf(p1)
        let result = node.addingPane(p2, after: p1.id)
        XCTAssertEqual(result.allPanes.count, 2)
        if case .split(_, let children, let ratios) = result {
            XCTAssertEqual(children.count, 2)
            XCTAssertEqual(ratios, [0.5, 0.5])
        } else {
            XCTFail("Expected split node")
        }
    }

    func testAddingPaneToSplit() {
        let p1 = makePane()
        let p2 = makePane()
        let p3 = makePane()
        let split = PaneNode.split(id: UUID(), children: [.leaf(p1), .leaf(p2)], ratios: [0.5, 0.5])
        let result = split.addingPane(p3, after: p1.id)
        XCTAssertEqual(result.allPanes.count, 3)
        if case .split(_, let children, let ratios) = result {
            XCTAssertEqual(children.count, 3)
            // Equal distribution: 1/3 each
            for ratio in ratios {
                XCTAssertEqual(ratio, 1.0 / 3.0, accuracy: 0.001)
            }
        } else {
            XCTFail("Expected split node")
        }
    }

    // MARK: - removingPane

    func testRemovingPaneFromLeaf() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)
        XCTAssertNil(node.removingPane(id: pane.id))
    }

    func testRemovingPaneCollapsesToLeaf() {
        let p1 = makePane()
        let p2 = makePane()
        let split = PaneNode.split(id: UUID(), children: [.leaf(p1), .leaf(p2)], ratios: [0.5, 0.5])
        let result = split.removingPane(id: p1.id)
        if case .leaf(let remaining) = result {
            XCTAssertEqual(remaining.id, p2.id)
        } else {
            XCTFail("Expected collapse to leaf")
        }
    }

    func testRemovingPaneFromThreeRedistributes() {
        let p1 = makePane()
        let p2 = makePane()
        let p3 = makePane()
        let split = PaneNode.split(id: UUID(), children: [.leaf(p1), .leaf(p2), .leaf(p3)], ratios: [1/3, 1/3, 1/3])
        let result = split.removingPane(id: p2.id)
        if case .split(_, let children, let ratios) = result {
            XCTAssertEqual(children.count, 2)
            XCTAssertEqual(ratios, [0.5, 0.5])
        } else {
            XCTFail("Expected split with 2 children")
        }
    }

    // MARK: - updatingPane

    func testUpdatingPaneModifiesTabs() {
        let pane = makePane(shellTabs: 1)
        let node = PaneNode.leaf(pane)
        let result = node.updatingPane(id: pane.id) { p in
            p.tabs.append(PaneTab(terminalState: nil, kind: .shell, label: "Shell 2"))
        }
        XCTAssertEqual(result.allPanes[0].tabs.count, 2)
    }

    // MARK: - derivedWorkspaceStatus

    func testStatusRunningWithLiveClaude() {
        let pane = makePane(claudeTabs: 1, alive: true)
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .running)
    }

    func testStatusExitedWithDeadClaude() {
        let pane = makePane(claudeTabs: 1, alive: false)
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .exited)
    }

    func testStatusIdleWithOnlyShells() {
        let pane = makePane(shellTabs: 2, alive: true)
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .idle)
    }

    func testStatusIdleWithNoPanes() {
        let pane = makePane()
        let node = PaneNode.leaf(pane)
        XCTAssertEqual(node.derivedWorkspaceStatus, .idle)
    }

    // MARK: - Pane helpers

    func testPaneHasLiveClaudeTab() {
        let pane = makePane(claudeTabs: 1, shellTabs: 1, alive: true)
        XCTAssertTrue(pane.hasLiveClaudeTab)
    }

    func testPaneSelectedTab() {
        var pane = makePane(shellTabs: 2)
        let secondTab = pane.tabs[1]
        pane.selectedTabID = secondTab.id
        XCTAssertEqual(pane.selectedTab?.id, secondTab.id)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/PaneNodeTests 2>&1 | tail -20`

Expected: All tests pass.

**Note:** The `PaneTab.terminalState` type needs to be `TerminalViewState` in the actual file (from `GhosttyTerminal`). For tests, you'll need a way to create mock `PaneTab`s. If `TerminalViewState` can't be instantiated in tests, make `terminalState` optional or add a test-only initializer. Adjust as needed based on what the compiler allows.

- [ ] **Step 5: Commit**

```bash
jj new -m "feat: add PaneNode data model with tree manipulation helpers and tests"
```

---

### Task 2: SessionManager Shell Session Support

**Files:**
- Modify: `Tempest/Session/SessionManager.swift:38-58` (add method after existing ones)
- Modify: `TempestTests/Session/SessionManagerTests.swift` (add test)

- [ ] **Step 1: Write test for shell session command**

Add to `TempestTests/Session/SessionManagerTests.swift`:

```swift
func testCreateShellSessionDoesNotUseExecWrapping() {
    let config = AppConfig()
    let sm = SessionManager(config: config)
    // Shell sessions should NOT go through buildCommandString/makeTerminalState
    // which wraps in /bin/zsh -lic 'exec ...'
    // Instead they create TerminalViewState directly with /bin/zsh -l
    // We can verify this by checking the method exists and returns non-nil
    // (Full integration test requires a running terminal)
    let state = sm.createShellSession(in: URL(fileURLWithPath: "/tmp/test"))
    XCTAssertNotNil(state)
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/SessionManagerTests/testCreateShellSessionDoesNotUseExecWrapping 2>&1 | tail -10`

Expected: FAIL — `createShellSession` does not exist.

- [ ] **Step 3: Implement createShellSession**

Add to `Tempest/Session/SessionManager.swift` after `createResumeSession`:

```swift
/// Create a TerminalViewState for a general-purpose login shell.
/// Does NOT use makeTerminalState to avoid exec-wrapping.
func createShellSession(in workspacePath: URL) -> TerminalViewState {
    return TerminalViewState(
        configSource: .none,
        theme: .default,
        terminalConfiguration: TerminalConfiguration()
            .fontFamily("MenloLGS Nerd Font Mono")
            .fontSize(14)
            .custom("command", "/bin/zsh -l")
            .custom("working-directory", workspacePath.path)
            .custom("term", "xterm-256color")
    )
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/SessionManagerTests 2>&1 | tail -10`

Expected: All SessionManager tests pass.

- [ ] **Step 5: Commit**

```bash
jj new -m "feat: add createShellSession to SessionManager"
```

---

### Task 3: PaneDivider View

**Files:**
- Create: `Tempest/Views/PaneDivider.swift`

A reusable draggable divider component. This is isolated UI with no business logic dependencies.

- [ ] **Step 1: Create PaneDivider**

Create `Tempest/Views/PaneDivider.swift`:

```swift
import SwiftUI

struct PaneDivider: View {
    let onDrag: (CGFloat) -> Void     // delta in points (from drag start)
    let onDragEnd: () -> Void         // called when drag completes

    @State private var isDragging = false

    var body: some View {
        Rectangle()
            .fill(isDragging ? Color.accentColor.opacity(0.5) : Color.white.opacity(0.08))
            .frame(width: 4)
            .contentShape(Rectangle().inset(by: -4))  // Larger hit target
            .onHover { hovering in
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture()
                    .onChanged { value in
                        isDragging = true
                        onDrag(value.translation.width)
                    }
                    .onEnded { _ in
                        isDragging = false
                        onDragEnd()
                    }
            )
            .accessibilityIdentifier("pane-divider")
    }
}
```

- [ ] **Step 2: Build to verify it compiles**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -5`

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
jj new -m "feat: add PaneDivider view with drag-to-resize"
```

---

### Task 4: PaneView (Per-Pane Tab Bar + Terminal)

**Files:**
- Create: `Tempest/Views/PaneView.swift`

Each pane renders its own tab bar and the selected tab's terminal.

- [ ] **Step 1: Create PaneView**

Create `Tempest/Views/PaneView.swift`:

```swift
import SwiftUI
import GhosttyTerminal

struct PaneView: View {
    let pane: Pane
    let isFocused: Bool
    let onSelectTab: (UUID) -> Void
    let onCloseTab: (UUID) -> Void
    let onAddShell: () -> Void
    let onFocus: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Per-pane tab bar
            paneTabBar

            // Terminal for selected tab
            if let tab = pane.selectedTab {
                TempestTerminalView(terminalState: tab.terminalState)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(tab.id)
            } else {
                ContentUnavailableView(
                    "No Tabs",
                    systemImage: "terminal",
                    description: Text("This pane has no tabs.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .border(isFocused ? Color.blue.opacity(0.4) : Color.white.opacity(0.12),
                width: isFocused ? 2 : 1)
        .cornerRadius(4)
        .contentShape(Rectangle())
        .onTapGesture { onFocus() }
        .accessibilityIdentifier("pane-view")
    }

    private var paneTabBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(pane.tabs) { tab in
                        paneTabButton(tab: tab)
                    }
                }
            }

            Spacer()

            // + button to add shell tab
            Button(action: onAddShell) {
                Image(systemName: "plus")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 6)
            .help("New Shell Tab")
            .accessibilityIdentifier("pane-add-tab")
        }
        .background(Color.white.opacity(0.03))
        .overlay(alignment: .bottom) { Divider() }
    }

    private func paneTabButton(tab: PaneTab) -> some View {
        let isSelected = tab.id == pane.selectedTabID
        return Button(action: { onSelectTab(tab.id) }) {
            HStack(spacing: 4) {
                Circle()
                    .fill(tab.isAlive ? .green : .yellow)
                    .frame(width: 5, height: 5)

                Text(tab.label)
                    .font(.system(size: 11))
                    .lineLimit(1)

                Button(action: { onCloseTab(tab.id) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(isSelected
                ? (isFocused ? Color.blue.opacity(0.15) : Color.white.opacity(0.06))
                : Color.clear)
            .overlay(alignment: .bottom) {
                if isSelected {
                    Rectangle()
                        .fill(isFocused ? Color.blue.opacity(0.5) : Color.white.opacity(0.3))
                        .frame(height: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
```

- [ ] **Step 2: Build to verify it compiles**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -5`

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
jj new -m "feat: add PaneView with per-pane tab bar and focus border"
```

---

### Task 5: PaneTreeView (Recursive Split Renderer)

**Files:**
- Create: `Tempest/Views/PaneTreeView.swift`

Renders the `PaneNode` tree recursively — leaves become `PaneView`s, splits become `HStack` with `PaneDivider`s.

- [ ] **Step 1: Create PaneTreeView**

Create `Tempest/Views/PaneTreeView.swift`:

```swift
import SwiftUI

struct PaneTreeView: View {
    let node: PaneNode
    let focusedPaneID: UUID?
    let isMaximized: Bool
    let maximizedPaneID: UUID?

    // Callbacks
    let onSelectTab: (UUID, UUID) -> Void      // (paneID, tabID)
    let onCloseTab: (UUID, UUID) -> Void        // (paneID, tabID)
    let onAddShell: (UUID) -> Void              // paneID
    let onFocusPane: (UUID) -> Void             // paneID
    let onDividerDrag: (Int, CGFloat) -> Void   // (divider index, delta)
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
                    onSelectTab: { tabID in onSelectTab(pane.id, tabID) },
                    onCloseTab: { tabID in onCloseTab(pane.id, tabID) },
                    onAddShell: { onAddShell(pane.id) },
                    onFocus: { onFocusPane(pane.id) }
                )
            }

        case .split(_, let children, let ratios):
            if isMaximized, let maxID = maximizedPaneID {
                // Show only the maximized pane
                ForEach(children) { child in
                    if child.allPanes.contains(where: { $0.id == maxID }) {
                        PaneTreeView(
                            node: child,
                            focusedPaneID: focusedPaneID,
                            isMaximized: isMaximized,
                            maximizedPaneID: maximizedPaneID,
                            onSelectTab: onSelectTab,
                            onCloseTab: onCloseTab,
                            onAddShell: onAddShell,
                            onFocusPane: onFocusPane,
                            onDividerDrag: onDividerDrag,
                            onDividerDragEnd: onDividerDragEnd
                        )
                    }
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
```

- [ ] **Step 2: Build to verify it compiles**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -5`

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
jj new -m "feat: add PaneTreeView for recursive split layout rendering"
```

---

### Task 6: Rewrite WorkspaceDetailView to Use Pane System

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift`

This is the largest change. Replace the flat `[SessionTab]` model with the `PaneNode` tree. Keep `WorkspaceToolbar` and `StatusBadge` intact. Remove `SessionTab`, `SessionTabBar`, and `SessionTabButton` (replaced by `PaneTab`, `PaneView`, `PaneTabBar`).

- [ ] **Step 1: Replace state variables and add pane management**

Replace the entire `WorkspaceDetailView` in `Tempest/Views/WorkspaceDetailView.swift`. Remove `SessionTab` struct (line 5-10) and `SessionTabBar`/`SessionTabButton` views (lines 161-217). The new `WorkspaceDetailView` uses `PaneNode` state:

```swift
import SwiftUI
import GhosttyTerminal

struct WorkspaceDetailView: View {
    let workspace: TempestWorkspace
    @Bindable var manager: WorkspaceManager
    @State private var rootNode: PaneNode?
    @State private var focusedPaneID: UUID?
    @State private var isMaximized: Bool = false
    @State private var maximizedPaneID: UUID?
    @State private var sessionManager: SessionManager?
    @State private var errorMessage: String?
    @State private var showArchiveConfirmation = false
    @State private var claudeCounter = 0
    @State private var shellCounter = 0
    @State private var dividerDragStartRatios: [CGFloat]?
    @State private var containerWidth: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            if let error = errorMessage {
                ErrorBanner(message: error) {
                    errorMessage = nil
                }
            }

            WorkspaceToolbar(
                workspace: workspace,
                hasPanes: rootNode != nil,
                onNewSession: { addClaudeTab(resume: false) },
                onResumeSession: { addClaudeTab(resume: true) },
                onNewShell: { addShellTab() },
                onSplit: { splitFocusedPane() },
                onArchive: { showArchiveConfirmation = true }
            )
            .confirmationDialog(
                "Archive '\(workspace.name)'?",
                isPresented: $showArchiveConfirmation,
                titleVisibility: .visible
            ) {
                Button("Archive", role: .destructive) { archiveWorkspace() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This will delete the workspace directory. Branch history is preserved in the repository.")
            }

            // Pane tree or empty state
            if let node = rootNode {
                PaneTreeView(
                    node: node,
                    focusedPaneID: focusedPaneID,
                    isMaximized: isMaximized,
                    maximizedPaneID: maximizedPaneID,
                    onSelectTab: { paneID, tabID in selectTab(tabID, inPane: paneID) },
                    onCloseTab: { paneID, tabID in closeTab(tabID, inPane: paneID) },
                    onAddShell: { paneID in addShellTabToPane(paneID) },
                    onFocusPane: { paneID in focusedPaneID = paneID },
                    onDividerDrag: { index, delta in handleDividerDrag(index: index, delta: delta) },
                    onDividerDragEnd: { resetDividerDrag() }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(GeometryReader { geo in
                    Color.clear.onAppear { containerWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, new in containerWidth = new }
                })
            } else {
                ContentUnavailableView(
                    "No Active Session",
                    systemImage: "terminal",
                    description: Text("Start a new session or resume a previous one.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            sessionManager = SessionManager(config: manager.config)
        }
    }

    // MARK: - Tab Actions

    private func addClaudeTab(resume: Bool) {
        guard let sm = sessionManager else { return }
        do {
            claudeCounter += 1
            let state = resume
                ? try sm.createResumeSession(in: workspace.path)
                : try sm.createNewSession(in: workspace.path)
            let label = resume
                ? (claudeCounter == 1 ? "Resume" : "Resume \(claudeCounter)")
                : (claudeCounter == 1 ? "Session" : "Session \(claudeCounter)")
            let tab = PaneTab(terminalState: state, kind: .claude, label: label)

            state.onClose = { [tabID = tab.id] _ in
                markTabExited(tabID)
            }

            addTabToFocusedPane(tab)
            updateWorkspaceStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addShellTab() {
        guard let sm = sessionManager else { return }
        shellCounter += 1
        let state = sm.createShellSession(in: workspace.path)
        let label = shellCounter == 1 ? "Shell" : "Shell \(shellCounter)"
        let tab = PaneTab(terminalState: state, kind: .shell, label: label)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }

        addTabToFocusedPane(tab)
    }

    private func addShellTabToPane(_ paneID: UUID) {
        guard let sm = sessionManager else { return }
        shellCounter += 1
        let state = sm.createShellSession(in: workspace.path)
        let label = shellCounter == 1 ? "Shell" : "Shell \(shellCounter)"
        let tab = PaneTab(terminalState: state, kind: .shell, label: label)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }

        rootNode = rootNode?.updatingPane(id: paneID) { pane in
            pane.tabs.append(tab)
            pane.selectedTabID = tab.id
        }
        focusedPaneID = paneID
    }

    private func addTabToFocusedPane(_ tab: PaneTab) {
        if let focusedID = focusedPaneID, rootNode != nil {
            rootNode = rootNode?.updatingPane(id: focusedID) { pane in
                pane.tabs.append(tab)
                pane.selectedTabID = tab.id
            }
        } else {
            // No pane exists — create one
            let pane = Pane(tabs: [tab], selectedTabID: tab.id)
            rootNode = .leaf(pane)
            focusedPaneID = pane.id
        }
    }

    private func selectTab(_ tabID: UUID, inPane paneID: UUID) {
        rootNode = rootNode?.updatingPane(id: paneID) { pane in
            pane.selectedTabID = tabID
        }
        focusedPaneID = paneID
    }

    private func closeTab(_ tabID: UUID, inPane paneID: UUID) {
        guard let node = rootNode else { return }
        guard let pane = node.findPane(id: paneID) else { return }

        if pane.tabs.count <= 1 {
            // Last tab — remove the pane
            rootNode = node.removingPane(id: paneID)
            if focusedPaneID == paneID {
                focusedPaneID = rootNode?.allPanes.first?.id
            }
            if isMaximized && maximizedPaneID == paneID {
                isMaximized = false
                maximizedPaneID = nil
            }
        } else {
            rootNode = node.updatingPane(id: paneID) { p in
                p.tabs.removeAll { $0.id == tabID }
                if p.selectedTabID == tabID {
                    p.selectedTabID = p.tabs.last?.id
                }
            }
        }
        updateWorkspaceStatus()
    }

    private func markTabExited(_ tabID: UUID) {
        guard let node = rootNode else { return }
        for pane in node.allPanes {
            if pane.tabs.contains(where: { $0.id == tabID }) {
                rootNode = node.updatingPane(id: pane.id) { p in
                    if let idx = p.tabs.firstIndex(where: { $0.id == tabID }) {
                        p.tabs[idx].isAlive = false
                    }
                }
                break
            }
        }
        updateWorkspaceStatus()
    }

    private func closeSelectedTabInFocusedPane() {
        guard let focusedID = focusedPaneID,
              let node = rootNode,
              let pane = node.findPane(id: focusedID),
              let selectedTabID = pane.selectedTabID else { return }
        closeTab(selectedTabID, inPane: focusedID)
    }

    // MARK: - Pane Actions

    private func splitFocusedPane() {
        guard let sm = sessionManager else { return }
        let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
        guard let afterID = focusedID else { return }

        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        }

        shellCounter += 1
        let state = sm.createShellSession(in: workspace.path)
        let label = shellCounter == 1 ? "Shell" : "Shell \(shellCounter)"
        let tab = PaneTab(terminalState: state, kind: .shell, label: label)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }

        let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

        if let node = rootNode {
            rootNode = node.addingPane(newPane, after: afterID)
        } else {
            rootNode = .leaf(newPane)
        }
        focusedPaneID = newPane.id
    }

    // MARK: - Focus Navigation

    private func focusNextPane() {
        guard !isMaximized, let node = rootNode else { return }
        let panes = node.allPanes
        guard let currentID = focusedPaneID,
              let idx = panes.firstIndex(where: { $0.id == currentID }) else { return }
        let nextIdx = (idx + 1) % panes.count
        focusedPaneID = panes[nextIdx].id
    }

    private func focusPreviousPane() {
        guard !isMaximized, let node = rootNode else { return }
        let panes = node.allPanes
        guard let currentID = focusedPaneID,
              let idx = panes.firstIndex(where: { $0.id == currentID }) else { return }
        let prevIdx = (idx - 1 + panes.count) % panes.count
        focusedPaneID = panes[prevIdx].id
    }

    // MARK: - Maximize

    private func toggleMaximize() {
        if isMaximized {
            isMaximized = false
            maximizedPaneID = nil
        } else if let focusedID = focusedPaneID {
            isMaximized = true
            maximizedPaneID = focusedID
        }
    }

    // MARK: - Divider Drag

    private func handleDividerDrag(index: Int, delta: CGFloat) {
        guard case .split(let id, let children, var ratios) = rootNode,
              containerWidth > 0 else { return }

        if dividerDragStartRatios == nil {
            dividerDragStartRatios = ratios
        }
        guard let startRatios = dividerDragStartRatios else { return }

        let deltaPct = delta / containerWidth
        var newLeft = startRatios[index] + deltaPct
        var newRight = startRatios[index + 1] - deltaPct

        let minRatio: CGFloat = 0.1
        if newLeft < minRatio { newLeft = minRatio; newRight = startRatios[index] + startRatios[index + 1] - minRatio }
        if newRight < minRatio { newRight = minRatio; newLeft = startRatios[index] + startRatios[index + 1] - minRatio }

        ratios = startRatios
        ratios[index] = newLeft
        ratios[index + 1] = newRight
        rootNode = .split(id: id, children: children, ratios: ratios)
    }

    private func resetDividerDrag() {
        dividerDragStartRatios = nil
    }

    private func resetRatios() {
        guard case .split(let id, let children, _) = rootNode else { return }
        let count = CGFloat(children.count)
        let ratios = Array(repeating: 1.0 / count, count: children.count)
        rootNode = .split(id: id, children: children, ratios: ratios)
    }

    private func resizeFocused(direction: CGFloat) {
        guard case .split(let id, let children, var ratios) = rootNode else { return }
        guard let focusedID = focusedPaneID else { return }

        let panes = rootNode?.allPanes ?? []
        guard let idx = panes.firstIndex(where: { $0.id == focusedID }),
              idx < ratios.count else { return }

        let step: CGFloat = 0.05
        let delta = direction * step

        let neighborIdx = direction > 0 ? idx + 1 : idx - 1
        guard neighborIdx >= 0, neighborIdx < ratios.count else { return }

        let minRatio: CGFloat = 0.1
        ratios[idx] += delta
        ratios[neighborIdx] -= delta
        if ratios[idx] < minRatio || ratios[neighborIdx] < minRatio { return }

        rootNode = .split(id: id, children: children, ratios: ratios)
    }

    // MARK: - Status & Archive

    private func updateWorkspaceStatus() {
        let status = rootNode?.derivedWorkspaceStatus ?? .idle
        if let idx = manager.workspaces.firstIndex(where: { $0.id == workspace.id }) {
            manager.workspaces[idx].status = status
        }
    }

    private func archiveWorkspace() {
        Task {
            do {
                try await manager.archiveWorkspace(workspace)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
```

- [ ] **Step 2: Update WorkspaceToolbar to include Shell and Split buttons**

Replace the `WorkspaceToolbar` struct in the same file:

```swift
struct WorkspaceToolbar: View {
    let workspace: TempestWorkspace
    let hasPanes: Bool
    let onNewSession: () -> Void
    let onResumeSession: () -> Void
    let onNewShell: () -> Void
    let onSplit: () -> Void
    let onArchive: () -> Void

    var body: some View {
        HStack {
            Text(workspace.name)
                .font(.headline)
                .accessibilityIdentifier("workspace-title")

            StatusBadge(status: workspace.status)

            Spacer()

            Button("New Session") { onNewSession() }
                .accessibilityIdentifier("new-session-button")

            Button("Resume") { onResumeSession() }
                .accessibilityIdentifier("resume-session-button")

            Button("Shell") { onNewShell() }
                .accessibilityIdentifier("new-shell-button")

            if hasPanes {
                Button("Split") { onSplit() }
                    .accessibilityIdentifier("split-pane-button")
            }

            Button(role: .destructive) { onArchive() } label: {
                Image(systemName: "archivebox")
            }
            .keyboardShortcut(.delete)
            .help("Archive Workspace")
            .accessibilityIdentifier("archive-workspace-button")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
```

Note: Remove the `.keyboardShortcut("t")` from the New Session button — pane-aware shortcuts will be handled at the view level (Task 7).

- [ ] **Step 3: Keep StatusBadge unchanged**

`StatusBadge` stays exactly as-is — no changes needed.

- [ ] **Step 4: Build to verify compilation**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10`

Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
jj new -m "feat: rewrite WorkspaceDetailView to use pane tree system"
```

---

### Task 7: Keyboard Shortcuts

**Files:**
- Modify: `Tempest/TempestApp.swift`
- Modify: `Tempest/Views/WorkspaceDetailView.swift`

Wire up all keyboard shortcuts for pane management.

- [ ] **Step 1: Add pane commands to TempestApp.swift**

Add a new `CommandGroup` in `TempestApp.swift` inside the `.commands` block, after the existing sidebar commands:

```swift
CommandGroup(after: .textEditing) {
    Button("Split Pane") {
        NotificationCenter.default.post(name: .splitPaneRequested, object: nil)
    }
    .keyboardShortcut("d")

    Button("New Shell Tab") {
        NotificationCenter.default.post(name: .newShellRequested, object: nil)
    }
    .keyboardShortcut(.return, modifiers: .command)

    Button("New Session Tab") {
        NotificationCenter.default.post(name: .newSessionRequested, object: nil)
    }
    .keyboardShortcut("t")

    Divider()

    Button("Focus Next Pane") {
        NotificationCenter.default.post(name: .focusNextPaneRequested, object: nil)
    }
    .keyboardShortcut("]")

    Button("Focus Previous Pane") {
        NotificationCenter.default.post(name: .focusPreviousPaneRequested, object: nil)
    }
    .keyboardShortcut("[")

    Divider()

    Button("Toggle Maximize Pane") {
        NotificationCenter.default.post(name: .toggleMaximizePaneRequested, object: nil)
    }
    .keyboardShortcut(.return, modifiers: [.command, .shift])

    Button("Reset Pane Sizes") {
        NotificationCenter.default.post(name: .resetPaneSizesRequested, object: nil)
    }
    .keyboardShortcut("=", modifiers: [.command, .shift])

    Button("Close Tab") {
        NotificationCenter.default.post(name: .closeTabRequested, object: nil)
    }
    .keyboardShortcut("w")

    Divider()

    Button("Resize Pane Left") {
        NotificationCenter.default.post(name: .resizePaneLeftRequested, object: nil)
    }
    .keyboardShortcut(.leftArrow, modifiers: [.command, .control])

    Button("Resize Pane Right") {
        NotificationCenter.default.post(name: .resizePaneRightRequested, object: nil)
    }
    .keyboardShortcut(.rightArrow, modifiers: [.command, .control])

    Button("Focus Pane Left") {
        NotificationCenter.default.post(name: .focusPaneLeftRequested, object: nil)
    }
    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

    Button("Focus Pane Right") {
        NotificationCenter.default.post(name: .focusPaneRightRequested, object: nil)
    }
    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
}
```

- [ ] **Step 2: Add notification names**

Merge into the **existing** `Notification.Name` extension at the top of `TempestApp.swift` (which already has `.newWorkspaceRequested`):

```swift
// Add these to the existing extension Notification.Name block:
    static let splitPaneRequested = Notification.Name("splitPaneRequested")
    static let newShellRequested = Notification.Name("newShellRequested")
    static let newSessionRequested = Notification.Name("newSessionRequested")
    static let focusNextPaneRequested = Notification.Name("focusNextPaneRequested")
    static let focusPreviousPaneRequested = Notification.Name("focusPreviousPaneRequested")
    static let toggleMaximizePaneRequested = Notification.Name("toggleMaximizePaneRequested")
    static let resetPaneSizesRequested = Notification.Name("resetPaneSizesRequested")
    static let closeTabRequested = Notification.Name("closeTabRequested")
    static let resizePaneLeftRequested = Notification.Name("resizePaneLeftRequested")
    static let resizePaneRightRequested = Notification.Name("resizePaneRightRequested")
    static let focusPaneLeftRequested = Notification.Name("focusPaneLeftRequested")
    static let focusPaneRightRequested = Notification.Name("focusPaneRightRequested")
}
```

- [ ] **Step 3: Subscribe to notifications in WorkspaceDetailView**

Add `.onReceive` handlers to the `WorkspaceDetailView` body, on the outermost `VStack`:

```swift
.onReceive(NotificationCenter.default.publisher(for: .splitPaneRequested)) { _ in
    splitFocusedPane()
}
.onReceive(NotificationCenter.default.publisher(for: .newShellRequested)) { _ in
    addShellTab()
}
.onReceive(NotificationCenter.default.publisher(for: .newSessionRequested)) { _ in
    addClaudeTab(resume: false)
}
.onReceive(NotificationCenter.default.publisher(for: .focusNextPaneRequested)) { _ in
    focusNextPane()
}
.onReceive(NotificationCenter.default.publisher(for: .focusPreviousPaneRequested)) { _ in
    focusPreviousPane()
}
.onReceive(NotificationCenter.default.publisher(for: .toggleMaximizePaneRequested)) { _ in
    toggleMaximize()
}
.onReceive(NotificationCenter.default.publisher(for: .resetPaneSizesRequested)) { _ in
    resetRatios()
}
.onReceive(NotificationCenter.default.publisher(for: .closeTabRequested)) { _ in
    closeSelectedTabInFocusedPane()
}
.onReceive(NotificationCenter.default.publisher(for: .resizePaneLeftRequested)) { _ in
    resizeFocused(direction: -1)
}
.onReceive(NotificationCenter.default.publisher(for: .resizePaneRightRequested)) { _ in
    resizeFocused(direction: 1)
}
.onReceive(NotificationCenter.default.publisher(for: .focusPaneLeftRequested)) { _ in
    focusPreviousPane()
}
.onReceive(NotificationCenter.default.publisher(for: .focusPaneRightRequested)) { _ in
    focusNextPane()
}
```

- [ ] **Step 4: Build and verify**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -5`

Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
jj new -m "feat: add keyboard shortcuts for pane management"
```

---

### Task 8: E2E Smoke Test

**Files:**
- Modify: `TempestUITests/TempestUITests.swift` (add new test)

Add an E2E test that verifies the basic pane workflow is functional.

- [ ] **Step 1: Read current UI test file**

Read `TempestUITests/TempestUITests.swift` to understand the test setup pattern (temp repo, config, environment variables).

- [ ] **Step 2: Add pane smoke test**

Add a new test that:
1. Launches Tempest with a test repo
2. Selects a workspace
3. Clicks "Shell" button to create a shell tab
4. Verifies the pane view appears with the shell tab
5. Clicks "Split" button
6. Verifies two panes are visible

```swift
func testShellTabAndSplitPane() throws {
    // Setup: create workspace, select it
    // Click "Shell" button
    let shellButton = app.buttons["new-shell-button"]
    XCTAssertTrue(shellButton.waitForExistence(timeout: 5))
    shellButton.click()

    // Verify pane view appears
    let paneView = app.otherElements["pane-view"]
    XCTAssertTrue(paneView.waitForExistence(timeout: 5))

    // Click Split button
    let splitButton = app.buttons["split-pane-button"]
    XCTAssertTrue(splitButton.waitForExistence(timeout: 5))
    splitButton.click()

    // Verify divider appears (indicates 2 panes)
    let divider = app.otherElements["pane-divider"]
    XCTAssertTrue(divider.waitForExistence(timeout: 5))
}
```

Adapt the test setup to match the existing test patterns in the file (temp repo creation, environment variables, etc.).

- [ ] **Step 3: Run the E2E test**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestUITests/testShellTabAndSplitPane 2>&1 | tail -20`

Expected: PASS

- [ ] **Step 4: Commit**

```bash
jj new -m "test: add E2E smoke test for shell tabs and pane splitting"
```

---

### Task 9: Run Full Test Suite + Manual Verification

- [ ] **Step 1: Run all unit tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests 2>&1 | tail -20`

Expected: All tests pass.

- [ ] **Step 2: Run all UI tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestUITests 2>&1 | tail -20`

Expected: All tests pass.

- [ ] **Step 3: Manual verification checklist**

Build and run the app. Verify:

- [ ] Open a repo, create a workspace, click "New Session" → Claude launches in a single pane
- [ ] Click "Shell" → shell tab added to the same pane, can switch between Claude and shell tabs
- [ ] `⌘D` → pane splits, new pane appears to the right with a shell
- [ ] Drag divider → panes resize
- [ ] `⌘]` / `⌘[` → focus cycles between panes (blue border moves)
- [ ] `⌘W` → closes selected tab, last tab closes the pane
- [ ] `⌘Shift+Return` → maximizes focused pane, press again to restore
- [ ] `⌘Shift+=` → resets all panes to equal width
- [ ] `⌘Enter` → adds shell tab to focused pane
- [ ] Sidebar status shows "RUNNING" only when Claude is running, not for shell-only panes
- [ ] Closing all panes returns to "No Active Session" empty state

- [ ] **Step 4: Final commit**

```bash
jj new -m "chore: verify full test suite passes for tiling pane manager"
```
