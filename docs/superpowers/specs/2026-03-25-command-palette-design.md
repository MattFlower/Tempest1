# Command Palette Design

**Date:** 2026-03-25
**Status:** Approved

## Overview

A command palette for Tempest, invoked with `⌘⇧P`, that provides fuzzy-searchable access to all application commands. Tab-capable commands support directional pane splitting via arrow keys.

## Requirements

- `⌘⇧P` opens a centered floating palette overlay
- Fuzzy search filters commands as the user types
- Enter opens tab-capable commands as a new tab in the focused pane
- Left arrow opens tab-capable commands as a pane to the left of the focused pane
- Right arrow opens tab-capable commands as a pane to the right of the focused pane
- Left/right arrow do nothing on action-only commands
- Keyboard shortcut hints displayed next to each command
- Small `⇄` indicator on commands that support pane splitting
- Palette dismisses after executing a command, pressing Escape, or clicking outside
- No backdrop dimming or blur — palette floats via drop shadow
- Includes workspace-switching commands (`⌘1`–`⌘9`)

## Architecture: Centralized Command Registry (Approach B)

### Data Model

#### `CommandOpenMode`

```swift
enum CommandOpenMode {
    case tab        // Enter: open as new tab in focused pane
    case paneLeft   // Left arrow: split left of focused pane
    case paneRight  // Right arrow: split right of focused pane
}
```

#### `PaletteCommand`

```swift
struct PaletteCommand: Identifiable {
    let id: String                          // e.g. "shell"
    let label: String                       // e.g. "New Shell Tab"
    let shortcutHint: String?               // e.g. "⌘⏎" (display only)
    let canOpenAsPane: Bool                 // supports left/right splitting
    let action: (CommandOpenMode) -> Void   // executed on selection
}
```

- Commands with `canOpenAsPane: false` ignore the `CommandOpenMode` parameter.
- The `action` closure captures workspace context and calls existing handler functions.
- `shortcutHint` is display-only — the palette does not bind actual shortcuts.

#### Command Registration

A `buildCommands()` function in `WorkspaceDetailView` constructs the full `[PaletteCommand]` array. Each command's action closure calls existing functions or new directional variants.

**Existing split functions** (all split to the right of the focused pane using `addingPane(_:after:)`):
- `splitFocusedPane()` — splits with a new shell
- `splitWithSession()` — splits with a new Claude session
- `splitWithBrowser()` — splits with a new browser
- `splitWithHistory()` — splits with chat history

**New directional split support needed:** The existing functions always insert to the right. To support left-side splits, `PaneNode` needs a new `addingPane(_:before:)` method (mirror of the existing `addingPane(_:after:)`). Then each existing `splitWith*` function gets a `direction` parameter (defaulting to `.right` to preserve current behavior):

```swift
enum SplitDirection {
    case left, right
}

// Refactored example — same pattern applies to splitWithSession, splitWithBrowser, splitWithHistory
private func splitFocusedPane(direction: SplitDirection = .right) {
    // ... existing setup code ...
    if let node = rootNode {
        switch direction {
        case .right: rootNode = node.addingPane(newPane, after: afterID)
        case .left:  rootNode = node.addingPane(newPane, before: afterID)
        }
    }
    // ... rest unchanged ...
}
```

**Tab-capable command example:**

```swift
PaletteCommand(id: "shell", label: "New Shell Tab", shortcutHint: "⌘⏎",
               canOpenAsPane: true) { mode in
    switch mode {
    case .tab:       addShellTab()
    case .paneLeft:  splitFocusedPane(direction: .left)
    case .paneRight: splitFocusedPane(direction: .right)
    }
}
```

**Action-only command example** (using existing notification names from `TempestApp.swift`):

```swift
// Open Repository uses .newWorkspaceRequested (triggers the file dialog)
PaletteCommand(id: "newWorkspace", label: "New Workspace", shortcutHint: "⌘⇧N",
               canOpenAsPane: false) { _ in
    NotificationCenter.default.post(name: .newWorkspaceRequested, object: nil)
}

// Commands with direct handler access call them directly
PaletteCommand(id: "closeTab", label: "Close Tab", shortcutHint: "⌘W",
               canOpenAsPane: false) { _ in
    closeSelectedTabInFocusedPane()
}
```

**Existing notification names** (defined in `TempestApp.swift`) used by action-only commands:
`newWorkspaceRequested`, `splitPaneRequested`, `newShellRequested`, `newSessionRequested`,
`focusNextPaneRequested`, `focusPreviousPaneRequested`, `toggleMaximizePaneRequested`,
`resetPaneSizesRequested`, `closeTabRequested`, `resizePaneLeftRequested`,
`resizePaneRightRequested`, `focusPaneLeftRequested`, `focusPaneRightRequested`,
`chatHistoryRequested`, `newBrowserRequested`, `viewModeDashboardRequested`,
`viewModeTerminalRequested`, `viewModeDiffRequested`

Since `buildCommands()` is defined inside `WorkspaceDetailView`, it has direct access to handler functions. Commands should prefer calling handlers directly over posting notifications where possible. Notifications are only needed for commands handled outside `WorkspaceDetailView` (e.g., open repository, new workspace, workspace switching).

### Full Command List

**Tab-capable commands** (`canOpenAsPane: true`):

| ID | Label | Shortcut |
|----|-------|----------|
| `shell` | New Shell Tab | `⌘⏎` |
| `claude` | Claude | `T` |
| `browser` | Browser | `⌘⇧B` |
| `history` | Chat History | `⌘⇧H` |

**Action-only commands** (`canOpenAsPane: false`):

| ID | Label | Shortcut |
|----|-------|----------|
| `openRepo` | Open Repository... | `⌘O` |
| `newWorkspace` | New Workspace | `⌘⇧N` |
| `closeTab` | Close Tab | `⌘W` |
| `splitPane` | Split Pane | `D` |
| `focusNextPane` | Focus Next Pane | `]` |
| `focusPrevPane` | Focus Previous Pane | `[` |
| `focusPaneLeft` | Focus Pane Left | `⌘⌥←` |
| `focusPaneRight` | Focus Pane Right | `⌘⌥→` |
| `toggleMaximize` | Toggle Maximize Pane | `⌘⇧⏎` |
| `resetPaneSizes` | Reset Pane Sizes | `⌘⇧=` |
| `resizePaneLeft` | Resize Pane Left | `⌘⌃←` |
| `resizePaneRight` | Resize Pane Right | `⌘⌃→` |
| `dashboardView` | Dashboard View | `⌘⇧1` |
| `terminalView` | Terminal View | `⌘⇧2` |
| `diffView` | Diff View | `⌘⇧3` |
| `toggleSidebar` | Toggle Sidebar | `\` |
| `workspace1`–`workspace9` | Switch to Workspace 1–9 | `⌘1`–`⌘9` |

## Fuzzy Search

### Algorithm

Subsequence matching: for each character in the query, find it (case-insensitive) in the remaining portion of the label. All characters must be found in order.

### Scoring (highest to lowest priority)

1. **Prefix match** — query matches start of label
2. **Word-boundary matches** — characters land at the start of words (after space or case change). "w1" matching "**W**orkspace **1**" scores high.
3. **Consecutive character runs** — "sh" matching "**Sh**ell" beats "**S**plit Rig**h**t"
4. **Shorter labels** — win ties

### Match Highlighting

Matched characters in each label are visually distinguished (bold or accent color) so the user can see what matched.

### Empty Query

When the search field is empty, all commands are shown in registration order.

## UI Structure

### Overlay Placement

`CommandPaletteView` is rendered as a `.overlay()` on the content area in `WorkspaceDetailView`, inside a `ZStack`. The palette is centered vertically and horizontally.

### Visual Properties

- Fixed width: ~450pt
- Height: determined by content, capped at ~10 visible items with scroll
- No backdrop dimming or blur
- Strong drop shadow for separation from content
- Rounded corners, consistent with app's dark theme

### Components

1. **Search field** — auto-focused on appear, placeholder "Search commands..."
2. **Results list** — filtered commands with highlighted selection
3. **Row layout:** label (with match highlighting) | `⇄` indicator (if `canOpenAsPane`) | shortcut badge
4. **Footer hint bar** — `↑↓ navigate  ⏎ open tab  ← pane left  → pane right  esc dismiss`

### Show/Dismiss Triggers

- `⌘⇧P` toggles the palette
- `Escape` dismisses
- Executing any command dismisses
- Clicking outside the palette dismisses

## Keyboard Handling

### Key Bindings (while palette is open)

| Key | Action |
|-----|--------|
| `↑` / `↓` | Move selection through filtered results |
| `⏎` | Execute selected command as `.tab` |
| `←` | If `canOpenAsPane`: execute as `.paneLeft`. Otherwise: no-op |
| `→` | If `canOpenAsPane`: execute as `.paneRight`. Otherwise: no-op |
| `Escape` | Dismiss palette |
| Text input | Updates search field, refilters, resets selection to first match |

### Key Interception

The palette uses a focused `TextField` combined with `.onKeyPress` modifiers on the palette container. Since the palette overlay sits above the pane tree in the `ZStack`, the focused `TextField` gets first crack at all key events, preventing leakage to Ghostty terminals underneath.

**Left/right arrow vs. cursor movement:** Left and right arrow keys serve double duty — cursor movement in the search field and pane-split execution. To avoid conflict: left/right arrow only trigger pane splitting when the search field is empty or when the cursor is at the corresponding edge of the text (left arrow at position 0, right arrow at the end). When the cursor is mid-text, left/right move the cursor as normal. If this proves awkward in practice, an alternative is to use modifier variants (e.g., `⌘←` / `⌘→`) for pane splitting, but try the simple approach first.

## File Changes

### New Files

- `Tempest/Views/CommandPaletteView.swift` — Palette UI: search field, results list, keyboard handling, fuzzy search
- `Tempest/Models/PaletteCommand.swift` — `PaletteCommand` struct, `CommandOpenMode` enum, fuzzy match/scoring logic

### Modified Files

- `Tempest/TempestApp.swift` — Add `⌘⇧P` shortcut, `.commandPaletteRequested` notification
- `Tempest/Views/WorkspaceDetailView.swift` — Add `@State var showCommandPalette`, overlay, `buildCommands()` function, notification handler
- `Tempest/Models/PaneNode.swift` — Add `addingPane(_:before:)` for left-side splits (mirror of existing `addingPane(_:after:)`)
- `Tempest/Views/WorkspaceDetailView.swift` — Also refactor `splitFocusedPane()`, `splitWithSession()`, `splitWithBrowser()`, `splitWithHistory()` to accept an optional `direction: SplitDirection` parameter (defaulting to `.right`)

### Unchanged Files

PaneView, PaneTreeView, WorkspaceManager, BrowserTabState, and all other existing views/models.
