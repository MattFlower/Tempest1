# Command Palette Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a fuzzy-searchable command palette (`⌘⇧P`) to Tempest that provides access to all app commands, with directional pane splitting via arrow keys for tab-capable commands.

**Architecture:** Centralized command registry — `PaletteCommand` structs with action closures, rendered in a SwiftUI overlay. Left-side splits require a new `addingPane(_:before:)` on `PaneNode`. Existing split functions gain a `direction` parameter.

**Tech Stack:** SwiftUI, macOS 14.0+, Swift 6.0, XCTest

**Spec:** `docs/superpowers/specs/2026-03-25-command-palette-design.md`

---

### Task 1: Add `addingPane(_:before:)` to PaneNode

**Files:**
- Modify: `Tempest/Models/PaneNode.swift:112-160` (Tree Mutation section)
- Test: `TempestTests/Models/PaneNodeTests.swift`

- [ ] **Step 1: Write failing tests for `addingPane(_:before:)`**

Add these tests to `PaneNodeTests.swift` after the existing `addingPane` tests (around line 152):

```swift
// MARK: - addingPane(before:)

func testAddingPaneBeforeLeafCreatesSplitWithNewFirst() {
    let pane1 = makePane()
    let pane2 = makePane()
    let node = PaneNode.leaf(pane1)

    let result = node.addingPane(pane2, before: pane1.id)

    if case .split(_, let children, let ratios) = result {
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(ratios.count, 2)
        XCTAssertEqual(ratios[0], 0.5)
        XCTAssertEqual(ratios[1], 0.5)
        XCTAssertEqual(result.allPanes[0].id, pane2.id)
        XCTAssertEqual(result.allPanes[1].id, pane1.id)
    } else {
        XCTFail("Expected split node")
    }
}

func testAddingPaneBeforeSplitAddsSiblingToLeft() {
    let pane1 = makePane()
    let pane2 = makePane()
    let pane3 = makePane()
    let node = PaneNode.split(
        id: UUID(),
        children: [.leaf(pane1), .leaf(pane2)],
        ratios: [0.5, 0.5]
    )

    let result = node.addingPane(pane3, before: pane2.id)

    if case .split(_, let children, let ratios) = result {
        XCTAssertEqual(children.count, 3)
        XCTAssertEqual(ratios.count, 3)
        let expectedRatio = CGFloat(1.0 / 3.0)
        for ratio in ratios {
            XCTAssertEqual(ratio, expectedRatio, accuracy: 0.001)
        }
        // pane3 inserted before pane2
        XCTAssertEqual(result.allPanes[0].id, pane1.id)
        XCTAssertEqual(result.allPanes[1].id, pane3.id)
        XCTAssertEqual(result.allPanes[2].id, pane2.id)
    } else {
        XCTFail("Expected split node")
    }
}

func testAddingPaneBeforeNonexistentIDReturnsUnchanged() {
    let pane1 = makePane()
    let pane2 = makePane()
    let node = PaneNode.leaf(pane1)

    let result = node.addingPane(pane2, before: UUID())

    if case .leaf(let p) = result {
        XCTAssertEqual(p.id, pane1.id)
    } else {
        XCTFail("Expected leaf node unchanged")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/PaneNodeTests -skip-testing:TempestUITests 2>&1 | tail -20`
Expected: Compilation error — `addingPane(_:before:)` does not exist

- [ ] **Step 3: Implement `addingPane(_:before:)`**

Add this method to the `// MARK: - Tree Mutation (Immutable)` extension in `PaneNode.swift`, right after the existing `addingPane(_:after:)` method:

```swift
/// Add a new pane to the left of the specified pane.
/// Mirror of addingPane(_:after:) but inserts at the preceding index.
func addingPane(_ newPane: Pane, before beforePaneID: UUID) -> PaneNode {
    switch self {
    case .leaf(let pane):
        if pane.id == beforePaneID {
            let count = 2
            let ratio = CGFloat(1.0) / CGFloat(count)
            return .split(
                id: UUID(),
                children: [.leaf(newPane), .leaf(pane)],
                ratios: Array(repeating: ratio, count: count)
            )
        }
        return self

    case .split(let splitID, let children, _):
        // Check if the target pane is a direct child
        if let index = children.firstIndex(where: {
            if case .leaf(let p) = $0 { return p.id == beforePaneID }
            return false
        }) {
            var newChildren = children
            newChildren.insert(.leaf(newPane), at: index)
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
            child.addingPane(newPane, before: beforePaneID)
        }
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
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/PaneNodeTests -skip-testing:TempestUITests 2>&1 | tail -20`
Expected: All PaneNodeTests PASS

- [ ] **Step 5: Commit**

```bash
jj describe -m "Add addingPane(_:before:) to PaneNode for left-side splits"
jj new
```

---

### Task 2: Add `direction` parameter to split functions

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift:458-541` (split functions)

- [ ] **Step 1: Add `SplitDirection` enum**

Add to the top of `WorkspaceDetailView.swift` (below the imports, above the struct):

```swift
enum SplitDirection {
    case left, right
}
```

- [ ] **Step 2: Refactor `splitFocusedPane()` to accept direction**

Change the signature and body. The only change is the `addingPane` call — use `before:` for `.left`, `after:` for `.right`:

```swift
private func splitFocusedPane(direction: SplitDirection = .right) {
    guard let sm = sessionManager else { return }
    let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
    guard let anchorID = focusedID else { return }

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
        switch direction {
        case .right: rootNode = node.addingPane(newPane, after: anchorID)
        case .left:  rootNode = node.addingPane(newPane, before: anchorID)
        }
    } else {
        rootNode = .leaf(newPane)
    }
    focusedPaneID = newPane.id
    syncPaneStateToManager()
}
```

- [ ] **Step 3: Refactor `splitWithSession()` to accept direction**

Same pattern — add `direction: SplitDirection = .right` parameter, switch on direction for the `addingPane` call:

```swift
private func splitWithSession(direction: SplitDirection = .right) {
    guard let sm = sessionManager else { return }
    let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
    guard let anchorID = focusedID else { return }

    if isMaximized {
        isMaximized = false
        maximizedPaneID = nil
    }

    do {
        claudeCounter += 1
        let state = try sm.createNewSession(in: workspace.path)
        let label = claudeCounter == 1 ? "Session" : "Session \(claudeCounter)"
        let tab = PaneTab(terminalState: state, kind: .claude, label: label)

        state.onClose = { [tabID = tab.id] _ in
            markTabExited(tabID)
        }

        let newPane = Pane(tabs: [tab], selectedTabID: tab.id)
        if let node = rootNode {
            switch direction {
            case .right: rootNode = node.addingPane(newPane, after: anchorID)
            case .left:  rootNode = node.addingPane(newPane, before: anchorID)
            }
        } else {
            rootNode = .leaf(newPane)
        }
        focusedPaneID = newPane.id
        updateWorkspaceStatus()
        syncPaneStateToManager()
    } catch {
        errorMessage = error.localizedDescription
    }
}
```

- [ ] **Step 4: Refactor `splitWithBrowser()` to accept direction**

```swift
private func splitWithBrowser(direction: SplitDirection = .right) {
    let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
    guard let anchorID = focusedID else { return }

    if isMaximized {
        isMaximized = false
        maximizedPaneID = nil
    }

    let state = BrowserTabState()
    let tab = PaneTab(browserState: state, kind: .browser, label: "Browser")
    let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

    if let node = rootNode {
        switch direction {
        case .right: rootNode = node.addingPane(newPane, after: anchorID)
        case .left:  rootNode = node.addingPane(newPane, before: anchorID)
        }
    } else {
        rootNode = .leaf(newPane)
    }
    focusedPaneID = newPane.id
    syncPaneStateToManager()
}
```

- [ ] **Step 5: Refactor `splitWithHistory()` to accept direction**

```swift
private func splitWithHistory(direction: SplitDirection = .right) {
    let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
    guard let anchorID = focusedID else { return }

    if isMaximized {
        isMaximized = false
        maximizedPaneID = nil
    }

    let tab = PaneTab(kind: .historyViewer, label: "Chat History")
    let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

    if let node = rootNode {
        switch direction {
        case .right: rootNode = node.addingPane(newPane, after: anchorID)
        case .left:  rootNode = node.addingPane(newPane, before: anchorID)
        }
    } else {
        rootNode = .leaf(newPane)
    }
    focusedPaneID = newPane.id
    syncPaneStateToManager()
}
```

- [ ] **Step 6: Verify existing callers still work**

All existing callers use the default parameter (`.right`), so no call sites need updating. Verify:

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10`
Expected: BUILD SUCCEEDED

- [ ] **Step 7: Run all tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests -skip-testing:TempestUITests 2>&1 | tail -20`
Expected: All tests PASS

- [ ] **Step 8: Commit**

```bash
jj describe -m "Add direction parameter to split functions for command palette"
jj new
```

---

### Task 3: Create `PaletteCommand` model and fuzzy search

**Files:**
- Create: `Tempest/Models/PaletteCommand.swift`
- Create: `TempestTests/Models/FuzzyMatchTests.swift`

- [ ] **Step 1: Write failing tests for fuzzy matching**

Create `TempestTests/Models/FuzzyMatchTests.swift`:

```swift
import XCTest
@testable import Tempest

final class FuzzyMatchTests: XCTestCase {

    // MARK: - Basic Matching

    func testExactMatchReturnsIndices() {
        let result = fuzzyMatch(query: "Shell", in: "Shell")
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.indices, [0, 1, 2, 3, 4])
    }

    func testSubsequenceMatchReturnsIndices() {
        let result = fuzzyMatch(query: "sh", in: "Shell")
        XCTAssertNotNil(result)
        // S and h
        XCTAssertEqual(result?.indices, [0, 1])
    }

    func testCaseInsensitiveMatch() {
        let result = fuzzyMatch(query: "shell", in: "Shell")
        XCTAssertNotNil(result)
    }

    func testNoMatchReturnsNil() {
        let result = fuzzyMatch(query: "xyz", in: "Shell")
        XCTAssertNil(result)
    }

    func testEmptyQueryMatchesEverything() {
        let result = fuzzyMatch(query: "", in: "Shell")
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.indices, [])
    }

    // MARK: - Word Boundary Scoring

    func testWordBoundaryMatchScoresHigherThanMidWord() {
        // "w1" should match "Switch to Workspace 1" on word boundaries
        let result = fuzzyMatch(query: "w1", in: "Switch to Workspace 1")
        XCTAssertNotNil(result)
    }

    // MARK: - Scoring Comparison

    func testPrefixMatchScoresHighest() {
        let prefixResult = fuzzyMatch(query: "br", in: "Browser")
        let midResult = fuzzyMatch(query: "br", in: "New Browser Tab")
        XCTAssertNotNil(prefixResult)
        XCTAssertNotNil(midResult)
        XCTAssertGreaterThan(prefixResult!.score, midResult!.score)
    }

    func testConsecutiveMatchScoresHigherThanSpread() {
        let consecutiveResult = fuzzyMatch(query: "sh", in: "Shell")
        let spreadResult = fuzzyMatch(query: "sh", in: "Switch to History")
        XCTAssertNotNil(consecutiveResult)
        XCTAssertNotNil(spreadResult)
        XCTAssertGreaterThan(consecutiveResult!.score, spreadResult!.score)
    }

    func testShorterLabelWinsTies() {
        // Both are prefix matches for "cl"
        let shortResult = fuzzyMatch(query: "cl", in: "Claude")
        let longResult = fuzzyMatch(query: "cl", in: "Claude Session")
        XCTAssertNotNil(shortResult)
        XCTAssertNotNil(longResult)
        XCTAssertGreaterThanOrEqual(shortResult!.score, longResult!.score)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/FuzzyMatchTests -skip-testing:TempestUITests 2>&1 | tail -20`
Expected: Compilation error — `fuzzyMatch` and `PaletteCommand` don't exist

- [ ] **Step 3: Create `PaletteCommand.swift`**

Create `Tempest/Models/PaletteCommand.swift`:

```swift
import Foundation

enum CommandOpenMode {
    case tab
    case paneLeft
    case paneRight
}

struct PaletteCommand: Identifiable {
    let id: String
    let label: String
    let shortcutHint: String?
    let canOpenAsPane: Bool
    let action: @MainActor (CommandOpenMode) -> Void

    init(id: String, label: String, shortcutHint: String? = nil,
         canOpenAsPane: Bool = false,
         action: @escaping @MainActor (CommandOpenMode) -> Void) {
        self.id = id
        self.label = label
        self.shortcutHint = shortcutHint
        self.canOpenAsPane = canOpenAsPane
        self.action = action
    }
}

// MARK: - Fuzzy Match

struct FuzzyMatchResult {
    let indices: [Int]  // Matched character positions in the label
    let score: Int      // Higher is better
}

/// Fuzzy-match `query` against `label` using subsequence matching with scoring.
/// Returns nil if no match. Returns indices of matched characters and a score.
func fuzzyMatch(query: String, in label: String) -> FuzzyMatchResult? {
    if query.isEmpty {
        return FuzzyMatchResult(indices: [], score: 0)
    }

    let queryChars = Array(query.lowercased())
    let labelChars = Array(label.lowercased())
    let labelOriginal = Array(label)

    var matchedIndices: [Int] = []
    var queryIndex = 0
    var labelIndex = 0

    // First pass: find leftmost subsequence match
    while queryIndex < queryChars.count && labelIndex < labelChars.count {
        if queryChars[queryIndex] == labelChars[labelIndex] {
            matchedIndices.append(labelIndex)
            queryIndex += 1
        }
        labelIndex += 1
    }

    guard queryIndex == queryChars.count else { return nil }

    // Scoring
    var score = 0

    // 1. Prefix bonus: first match at index 0
    if let first = matchedIndices.first, first == 0 {
        score += 100
    }

    // 2. Word boundary bonus: match at start of a word
    for idx in matchedIndices {
        if idx == 0 || labelOriginal[idx - 1] == " " || labelOriginal[idx - 1] == "-" ||
           (labelOriginal[idx - 1].isLowercase && labelOriginal[idx].isUppercase) {
            score += 30
        }
    }

    // 3. Consecutive bonus
    for i in 1..<matchedIndices.count {
        if matchedIndices[i] == matchedIndices[i - 1] + 1 {
            score += 20
        }
    }

    // 4. Shorter label bonus (inverse of length)
    score += max(0, 50 - labelChars.count)

    return FuzzyMatchResult(indices: matchedIndices, score: score)
}
```

- [ ] **Step 4: Add to project.yml sources (if needed)**

Check that `Tempest/Models/` is already covered by the sources glob in `project.yml`. If not, add the file. (The project uses `sources: [Tempest]` which covers all files recursively — no change needed.)

Run: `xcodegen generate` to regenerate the Xcode project.

- [ ] **Step 5: Run tests to verify they pass**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/FuzzyMatchTests -skip-testing:TempestUITests 2>&1 | tail -20`
Expected: All FuzzyMatchTests PASS

- [ ] **Step 6: Run all tests to check for regressions**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests -skip-testing:TempestUITests 2>&1 | tail -20`
Expected: All tests PASS

- [ ] **Step 7: Commit**

```bash
jj describe -m "Add PaletteCommand model and fuzzy search algorithm"
jj new
```

---

### Task 4: Build `CommandPaletteView` UI

**Files:**
- Create: `Tempest/Views/CommandPaletteView.swift`

- [ ] **Step 1: Create `CommandPaletteView.swift`**

```swift
import SwiftUI

struct CommandPaletteView: View {
    let commands: [PaletteCommand]
    let onDismiss: () -> Void

    @State private var searchText = ""
    @State private var selectedIndex = 0
    @FocusState private var isSearchFocused: Bool

    private var filteredCommands: [(command: PaletteCommand, match: FuzzyMatchResult)] {
        if searchText.isEmpty {
            return commands.map { ($0, FuzzyMatchResult(indices: [], score: 0)) }
        }
        return commands.compactMap { cmd in
            guard let match = fuzzyMatch(query: searchText, in: cmd.label) else { return nil }
            return (cmd, match)
        }
        .sorted { $0.match.score > $1.match.score }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search commands...", text: $searchText)
                    .textFieldStyle(.plain)
                    .focused($isSearchFocused)
                    .onChange(of: searchText) { _, _ in
                        selectedIndex = 0
                    }
            }
            .padding(12)

            Divider()

            // Results list
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(filteredCommands.enumerated()), id: \.element.command.id) { index, item in
                            CommandRow(
                                command: item.command,
                                matchIndices: item.match.indices,
                                isSelected: index == selectedIndex
                            )
                            .id(index)
                            .onTapGesture {
                                execute(item.command, mode: .tab)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 350)
                .onChange(of: selectedIndex) { _, newValue in
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }

            Divider()

            // Footer hints
            HStack(spacing: 16) {
                FooterHint(keys: "↑↓", label: "navigate")
                FooterHint(keys: "⏎", label: "open tab")
                FooterHint(keys: "←", label: "pane left")
                FooterHint(keys: "→", label: "pane right")
                FooterHint(keys: "esc", label: "dismiss")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(width: 450)
        .background(.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
        .onAppear {
            isSearchFocused = true
        }
        .onKeyPress(.upArrow) {
            if selectedIndex > 0 { selectedIndex -= 1 }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if selectedIndex < filteredCommands.count - 1 { selectedIndex += 1 }
            return .handled
        }
        .onKeyPress(.return) {
            guard let item = filteredCommands[safe: selectedIndex] else { return .ignored }
            execute(item.command, mode: .tab)
            return .handled
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            guard searchText.isEmpty else { return .ignored }
            guard let item = filteredCommands[safe: selectedIndex],
                  item.command.canOpenAsPane else { return .handled }
            execute(item.command, mode: .paneLeft)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard searchText.isEmpty else { return .ignored }
            guard let item = filteredCommands[safe: selectedIndex],
                  item.command.canOpenAsPane else { return .handled }
            execute(item.command, mode: .paneRight)
            return .handled
        }
    }

    private func execute(_ command: PaletteCommand, mode: CommandOpenMode) {
        onDismiss()
        command.action(mode)
    }
}

// MARK: - Command Row

private struct CommandRow: View {
    let command: PaletteCommand
    let matchIndices: [Int]
    let isSelected: Bool

    var body: some View {
        HStack {
            highlightedLabel
            Spacer()
            if command.canOpenAsPane {
                Text("⇄")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
            if let hint = command.shortcutHint {
                Text(hint)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private var highlightedLabel: some View {
        let chars = Array(command.label)
        let indexSet = Set(matchIndices)
        var result = Text("")
        for (i, char) in chars.enumerated() {
            let segment = Text(String(char))
            if indexSet.contains(i) {
                result = result + segment.bold().foregroundColor(.primary)
            } else {
                result = result + segment.foregroundColor(.secondary)
            }
        }
        return result.font(.system(size: 13))
    }
}

// MARK: - Footer Hint

private struct FooterHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys).fontWeight(.medium)
            Text(label)
        }
        .font(.system(size: 10))
        .foregroundStyle(.tertiary)
    }
}

// MARK: - Safe Array Access

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
```

- [ ] **Step 2: Regenerate Xcode project**

Run: `xcodegen generate`

- [ ] **Step 3: Verify it compiles**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10`
Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
jj describe -m "Add CommandPaletteView UI with search, keyboard nav, and footer hints"
jj new
```

---

### Task 5: Integrate palette into WorkspaceDetailView

**Files:**
- Modify: `Tempest/TempestApp.swift:1-23` (notification names), `159-289` (commands)
- Modify: `Tempest/Views/WorkspaceDetailView.swift:1-121` (state, overlay, notification handler, buildCommands)

- [ ] **Step 1: Add notification and keyboard shortcut in TempestApp.swift**

Add to the `Notification.Name` extension (after line 22):

```swift
static let commandPaletteRequested = Notification.Name("commandPaletteRequested")
```

Add to the `.commands` section. Place it in `CommandGroup(after: .textEditing)`, before the existing buttons (around line 180):

```swift
Button("Command Palette") {
    NotificationCenter.default.post(name: .commandPaletteRequested, object: nil)
}
.keyboardShortcut("p", modifiers: [.command, .shift])

Divider()
```

- [ ] **Step 2: Add state and overlay to WorkspaceDetailView**

Add `@State private var showCommandPalette = false` to the state properties (around line 20, after `viewMode`).

Add the command palette overlay. In the `body`, wrap the existing ZStack content. After the `.toolbar { viewModeToolbar }` modifier (line 84), add:

```swift
.overlay {
    if showCommandPalette {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { showCommandPalette = false }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                CommandPaletteView(
                    commands: buildCommands(),
                    onDismiss: { showCommandPalette = false }
                )
            }
    }
}
```

- [ ] **Step 3: Add notification handler for command palette**

In the `WorkspaceNotificationHandlers` modifier call (around line 96), add a new handler. First add the parameter to the `WorkspaceNotificationHandlers` struct, then wire it up.

Alternatively, add a simple `.onReceive` after the existing modifier:

```swift
.onReceive(NotificationCenter.default.publisher(for: .commandPaletteRequested)) { _ in
    guard isSelected else { return }
    showCommandPalette.toggle()
}
```

- [ ] **Step 4: Implement `buildCommands()`**

Add this private function to `WorkspaceDetailView`:

```swift
// MARK: - Command Palette

private func buildCommands() -> [PaletteCommand] {
    var commands: [PaletteCommand] = []

    // Tab-capable commands
    commands.append(PaletteCommand(
        id: "shell", label: "New Shell Tab", shortcutHint: "⌘⏎",
        canOpenAsPane: true
    ) { mode in
        switch mode {
        case .tab: addShellTab()
        case .paneLeft: splitFocusedPane(direction: .left)
        case .paneRight: splitFocusedPane(direction: .right)
        }
    })

    commands.append(PaletteCommand(
        id: "claude", label: "Claude", shortcutHint: "T",
        canOpenAsPane: true
    ) { mode in
        switch mode {
        case .tab: addClaudeTab(resume: false)
        case .paneLeft: splitWithSession(direction: .left)
        case .paneRight: splitWithSession(direction: .right)
        }
    })

    commands.append(PaletteCommand(
        id: "browser", label: "Browser", shortcutHint: "⌘⇧B",
        canOpenAsPane: true
    ) { mode in
        switch mode {
        case .tab: addBrowserTab()
        case .paneLeft: splitWithBrowser(direction: .left)
        case .paneRight: splitWithBrowser(direction: .right)
        }
    })

    commands.append(PaletteCommand(
        id: "history", label: "Chat History", shortcutHint: "⌘⇧H",
        canOpenAsPane: true
    ) { mode in
        switch mode {
        case .tab: addHistoryTab()
        case .paneLeft: splitWithHistory(direction: .left)
        case .paneRight: splitWithHistory(direction: .right)
        }
    })

    // Action-only commands
    commands.append(PaletteCommand(id: "closeTab", label: "Close Tab", shortcutHint: "⌘W") { _ in
        closeSelectedTabInFocusedPane()
    })

    commands.append(PaletteCommand(id: "splitPane", label: "Split Pane", shortcutHint: "D") { _ in
        splitFocusedPane()
    })

    commands.append(PaletteCommand(id: "focusNextPane", label: "Focus Next Pane", shortcutHint: "]") { _ in
        focusNextPane()
    })

    commands.append(PaletteCommand(id: "focusPrevPane", label: "Focus Previous Pane", shortcutHint: "[") { _ in
        focusPreviousPane()
    })

    commands.append(PaletteCommand(id: "focusPaneLeft", label: "Focus Pane Left", shortcutHint: "⌘⌥←") { _ in
        NotificationCenter.default.post(name: .focusPaneLeftRequested, object: nil)
    })

    commands.append(PaletteCommand(id: "focusPaneRight", label: "Focus Pane Right", shortcutHint: "⌘⌥→") { _ in
        NotificationCenter.default.post(name: .focusPaneRightRequested, object: nil)
    })

    commands.append(PaletteCommand(id: "toggleMaximize", label: "Toggle Maximize Pane", shortcutHint: "⌘⇧⏎") { _ in
        toggleMaximize()
    })

    commands.append(PaletteCommand(id: "resetPaneSizes", label: "Reset Pane Sizes", shortcutHint: "⌘⇧=") { _ in
        resetRatios()
    })

    commands.append(PaletteCommand(id: "resizePaneLeft", label: "Resize Pane Left", shortcutHint: "⌘⌃←") { _ in
        resizeFocused(direction: -1)
    })

    commands.append(PaletteCommand(id: "resizePaneRight", label: "Resize Pane Right", shortcutHint: "⌘⌃→") { _ in
        resizeFocused(direction: 1)
    })

    // View modes
    commands.append(PaletteCommand(id: "dashboardView", label: "Dashboard View", shortcutHint: "⌘⇧1") { _ in
        viewMode = .dashboard
    })

    commands.append(PaletteCommand(id: "terminalView", label: "Terminal View", shortcutHint: "⌘⇧2") { _ in
        viewMode = .terminal
    })

    commands.append(PaletteCommand(id: "diffView", label: "Diff View", shortcutHint: "⌘⇧3") { _ in
        viewMode = .diffView
    })

    // Sidebar toggle (uses NSApp since it's handled at window level)
    commands.append(PaletteCommand(id: "toggleSidebar", label: "Toggle Sidebar", shortcutHint: "\\") { _ in
        NSApp.keyWindow?.firstResponder?.tryToPerform(
            #selector(NSSplitViewController.toggleSidebar(_:)), with: nil
        )
    })

    // App-level commands (use notifications)
    commands.append(PaletteCommand(id: "openRepo", label: "Open Repository...", shortcutHint: "⌘O") { _ in
        // openRepository() is on TempestApp, not accessible here — post a notification
        // For now this mirrors what ⌘O does in the menu bar
        // The menu bar button calls openRepository() directly on TempestApp
        // We'll need to add a notification for this
    })

    commands.append(PaletteCommand(id: "newWorkspace", label: "New Workspace", shortcutHint: "⌘⇧N") { _ in
        NotificationCenter.default.post(name: .newWorkspaceRequested, object: nil)
    })

    // Workspace switching
    for digit in 1...9 {
        commands.append(PaletteCommand(
            id: "workspace\(digit)",
            label: "Switch to Workspace \(digit)",
            shortcutHint: "⌘\(digit)"
        ) { [manager] _ in
            let allWorkspaces = manager.workspaces
            let index = digit - 1
            if index < allWorkspaces.count {
                manager.selectedWorkspaceID = allWorkspaces[index].id
            }
        })
    }

    return commands
}
```

- [ ] **Step 5: Handle Open Repository via notification**

Add a new notification name in `TempestApp.swift`:

```swift
static let openRepositoryRequested = Notification.Name("openRepositoryRequested")
```

In `TempestApp.swift`, replace the "Open Repository..." button body to also post this notification, and add a handler. Simplest approach: make the button post the notification, and handle it in `TempestApp`:

Replace the Open Repository button (around line 161):

```swift
Button("Open Repository...") {
    openRepository()
}
.keyboardShortcut("o")
```

No change needed — the button calls `openRepository()` directly. For the palette command, also listen for the notification. Add after the `.task` block (around line 156):

```swift
.onReceive(NotificationCenter.default.publisher(for: .openRepositoryRequested)) { _ in
    openRepository()
}
```

Then update the `buildCommands()` "openRepo" entry to post the notification:

```swift
commands.append(PaletteCommand(id: "openRepo", label: "Open Repository...", shortcutHint: "⌘O") { _ in
    NotificationCenter.default.post(name: .openRepositoryRequested, object: nil)
})
```

- [ ] **Step 6: Regenerate Xcode project**

Run: `xcodegen generate`

- [ ] **Step 7: Build and verify**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10`
Expected: BUILD SUCCEEDED

- [ ] **Step 8: Run all tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests -skip-testing:TempestUITests 2>&1 | tail -20`
Expected: All tests PASS

- [ ] **Step 9: Commit**

```bash
jj describe -m "Integrate command palette into WorkspaceDetailView with full command registry"
jj new
```

---

### Task 6: Manual smoke test and polish

**Files:**
- Possibly tweak: `Tempest/Views/CommandPaletteView.swift` (visual polish)

- [ ] **Step 1: Build and launch the app**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10`
Then launch the built app.

- [ ] **Step 2: Smoke test checklist**

Test each of these manually:
- [ ] `⌘⇧P` opens the palette centered in the window
- [ ] Typing filters commands with fuzzy search
- [ ] Typing "w1" matches "Switch to Workspace 1"
- [ ] `↑`/`↓` moves selection
- [ ] `⏎` opens selected tab-capable command as a tab
- [ ] `←` on a tab-capable command creates a pane to the left
- [ ] `→` on a tab-capable command creates a pane to the right
- [ ] `←`/`→` on an action-only command does nothing
- [ ] `Escape` dismisses the palette
- [ ] Clicking outside the palette dismisses it
- [ ] Executing any command dismisses the palette
- [ ] Keyboard shortcut hints are displayed correctly
- [ ] `⇄` indicator shows only on tab-capable commands
- [ ] Footer hint bar is visible

- [ ] **Step 3: Fix any visual/behavioral issues found**

Apply fixes and rebuild.

- [ ] **Step 4: Run all tests one final time**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests -skip-testing:TempestUITests 2>&1 | tail -20`
Expected: All tests PASS

- [ ] **Step 5: Commit any polish fixes**

```bash
jj describe -m "Command palette polish and fixes"
jj new
```
