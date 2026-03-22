# Tiling Pane Manager — Design Specification

**Date:** 2026-03-21
**Status:** Draft
**Scope:** Multi-pane terminal tiling with tabs-within-panes for Tempest workspaces

---

## Overview

Tempest v1 supports multiple Claude Code session tabs per workspace, but users need general-purpose shell access alongside Claude without leaving the app. The tiling pane manager adds the ability to split the workspace view into multiple vertical panes, each holding its own set of tabbed terminals (Claude sessions and/or shells).

### Problem

Working with Claude Code requires frequent context switches to a separate terminal — running `jj diff`, checking build output, opening Neovim, running tests. Currently, users must leave Tempest for all of these.

### Solution

A flat, n-ary vertical split pane system where each pane holds tabbed terminals of any type (Claude or shell). Panes are created via keyboard shortcut or toolbar button, and terminals within each pane are managed via a per-pane tab bar.

### Design Goals

- **Side-by-side workflow** — watch Claude in one pane while running commands in another
- **Vim/tmux-familiar** — keyboard-driven splitting, navigation, and resizing
- **Minimal disruption** — extends the existing tab model rather than replacing it
- **Type-agnostic panes** — any pane can hold any mix of Claude and shell tabs

---

## Data Model

### PaneTab

Replaces the existing `SessionTab`. Each tab wraps a libghostty `TerminalViewState`.

```swift
enum PaneTabKind {
    case claude   // Claude Code session (new or resume)
    case shell    // General-purpose login shell
}

struct PaneTab: Identifiable {
    let id: UUID
    let terminalState: TerminalViewState
    let kind: PaneTabKind
    let label: String      // "Claude #1", "Shell #2", etc.
    var isAlive: Bool      // Process still running
}
```

### Pane

A container for multiple tabs. One tab is selected/visible at a time.

```swift
struct Pane: Identifiable {
    let id: UUID
    var tabs: [PaneTab]
    var selectedTabID: UUID?

    var selectedTab: PaneTab? {
        tabs.first { $0.id == selectedTabID }
    }
}
```

### PaneNode

The layout tree. Flat n-ary model — splitting adds siblings, not nested sub-trees.

```swift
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

When there's only one pane, the root is `.leaf(pane)`. After the first split, the root becomes `.split(children: [leaf1, leaf2], ratios: [0.5, 0.5])`. Subsequent splits append to the same `.split` node.

**No horizontal splits.** All splits are vertical (left-to-right). This keeps the model simple and is the natural layout for a wide display.

**Ratio management:** Panes default to equal width distribution. Dividers are draggable for manual adjustment. The `ratios` array has one entry per child, summing to 1.0. When a pane is added or removed, ratios reset to equal distribution (e.g., 3 panes → `[0.333, 0.333, 0.333]`).

---

## SessionManager Changes

One new method for creating shell sessions. **Important:** The existing `makeTerminalState` already wraps every command in `/bin/zsh -lic 'exec <command>'`. For shell sessions, we don't want double-wrapping or `exec` semantics (exec replaces the process, which is wrong for an interactive shell). Instead, `createShellSession` creates the `TerminalViewState` directly without going through `makeTerminalState`:

```swift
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

The shell starts in the workspace directory with a login shell so the user's full environment is available. No `exec` wrapping — the shell process persists as-is.

**Process exit detection:** Shell tabs use the same `TerminalViewState.onClose` callback as Claude tabs to detect when the shell process exits and update `PaneTab.isAlive`.

---

## UI Structure

### Layout

```
WorkspaceDetailView
├── ErrorBanner (conditional)
├── WorkspaceToolbar (name, status, buttons: New Session, Resume, Shell, Split)
└── PaneTreeView (renders the PaneNode tree)
    ├── PaneView (one per leaf)
    │   ├── PaneTabBar (per-pane tab bar: tabs + close buttons + "+" button)
    │   └── TempestTerminalView (the selected tab's terminal)
    ├── PaneDivider (draggable, between each pane)
    └── PaneView ...
```

### PaneView

Each pane renders:
1. **PaneTabBar** — horizontal list of tabs with status dots, labels, close buttons, and a `+` button that creates a new shell tab in that pane
2. **TempestTerminalView** — the selected tab's terminal, taking up the remaining space
3. **Focus border** — a subtle blue border (`2px`, `rgba(59,130,246,0.4)`) when focused; gray border (`1px`) when unfocused

### PaneDivider

A thin vertical bar (4px wide) between adjacent panes. Draggable to resize. Shows a grip handle on hover. Resizing adjusts the ratios of the two adjacent children.

### Focus Tracking

One pane is focused at any time. The focused pane:
- Receives all keyboard input
- Shows a blue accent border
- Is the target for `⌘T`, `⌘Enter`, resume, and `⌘D` actions

Focus changes via:
- Clicking in a pane
- `⌘]` / `⌘[` to cycle through panes
- `⌘Option+Left/Right` to jump by direction

---

## Keyboard Shortcuts

### Pane Management

| Shortcut | Action |
|----------|--------|
| `⌘D` | Split: add a new pane (with a shell tab) to the right of the focused pane |
| `⌘W` | Close the selected tab in the focused pane. If last tab, close the pane. |

### Pane Navigation

| Shortcut | Action |
|----------|--------|
| `⌘]` | Focus next pane (cycle right) |
| `⌘[` | Focus previous pane (cycle left) |
| `⌘Option+Left` | Focus pane to the left |
| `⌘Option+Right` | Focus pane to the right |

### Pane Resizing

| Shortcut | Action |
|----------|--------|
| `⌘Ctrl+Left/Right` | Move nearest divider by ~5% |
| `⌘Shift+=` | Reset all panes to equal width |
| `⌘Shift+Return` | Toggle maximize/restore focused pane |

### Tab Management (within focused pane)

| Shortcut | Action |
|----------|--------|
| `⌘T` | New Claude session tab in focused pane |
| `⌘Enter` | New shell tab in focused pane |

### Toolbar Buttons

| Button | Action |
|--------|--------|
| New Session | Creates Claude tab in focused pane (same as `⌘T`) |
| Resume | Creates Claude `-c` tab in focused pane |
| Shell | Creates shell tab in focused pane (same as `⌘Enter`) |
| Split | Adds a new pane to the right (same as `⌘D`) |

### Shortcut Implementation

In v1, `⌘T` is registered as a `.keyboardShortcut` on the "New Session" toolbar button. With panes, `⌘T` needs to be pane-focus-aware — it must create a Claude tab in the *focused* pane, not just call a global action. The approach: move pane-aware shortcuts (`⌘T`, `⌘Enter`, `⌘D`, `⌘W`, `⌘]`, `⌘[`) to `WorkspaceDetailView` level using `.onKeyPress` or SwiftUI keyboard shortcut modifiers that reference the focused pane state. The toolbar buttons remain as discoverable UI but call the same pane-aware actions.

### Preserved Shortcuts

All existing shortcuts are unchanged: `⌘1-9` (workspace), `⌘N` (new workspace), `⌘Shift+N` (new workspace sheet), `⌘O` (open repo), `⌘\` (toggle sidebar), `⌘⌫` (archive).

---

## Workspace Status

Status is derived exclusively from **Claude tabs** across all panes. Shell tabs are ignored for status purposes.

- **`.running`** — at least one Claude tab has a live process
- **`.exited`** — all Claude tabs have exited (regardless of shell tab state)
- **`.idle`** — no Claude tabs exist in any pane

This ensures the sidebar status dots answer "is Claude working?" rather than "is anything running?"

The existing `.error(String)` status is orthogonal — it represents workspace-level errors (e.g., directory deleted externally) and is unchanged by the pane system.

---

## Lifecycle Behaviors

### Splitting

`⌘D` creates a new pane with one fresh shell tab (cd'd to workspace directory) and inserts it to the right of the focused pane. All panes redistribute to equal widths.

### Closing a Tab (`⌘W`)

Closes the selected tab in the focused pane. If the tab had a running process, the process is terminated. If it was the last tab in the pane, the pane itself is removed and remaining panes redistribute to equal widths. If it was the last pane, the workspace returns to the "No Active Session" empty state.

### Closing a Pane

Panes are closed implicitly when their last tab is closed. There is no explicit "close pane" shortcut — `⌘W` handles it naturally.

### Pane Maximization

`⌘Shift+Return` toggles the focused pane between maximized and normal state. When maximized, the focused pane takes 100% of the workspace area and all other panes are hidden (but remain alive — processes keep running). The pane header shows a "maximized" indicator. Pressing `⌘Shift+Return` again restores the previous split layout. Focus navigation (`⌘]` / `⌘[`) is disabled while maximized. Splitting (`⌘D`) while maximized exits maximize mode and creates the split.

### Initial State

When a workspace is first selected (or after app restart), there are no panes. The user sees the "No Active Session" empty state and creates their first terminal via New Session, Resume, or Shell. This creates a single full-width pane with one tab.

### Layout Persistence

**Deferred.** Split layouts are not persisted across app restarts. On restart, workspaces start with no panes. Claude sessions can be resumed via the Resume button (which launches `claude -c`).

---

## New Files

| File | Purpose |
|------|---------|
| `Tempest/Models/PaneNode.swift` | `PaneNode`, `Pane`, `PaneTab`, `PaneTabKind` types and tree manipulation helpers |
| `Tempest/Views/PaneTreeView.swift` | Recursive SwiftUI view that renders the `PaneNode` tree |
| `Tempest/Views/PaneView.swift` | Single pane: tab bar + terminal + focus border |
| `Tempest/Views/PaneTabBar.swift` | Per-pane horizontal tab bar |
| `Tempest/Views/PaneDivider.swift` | Draggable vertical divider between panes |

## Modified Files

| File | Change |
|------|--------|
| `Tempest/Views/WorkspaceDetailView.swift` | Replace `[SessionTab]` / `SessionTabBar` with `PaneNode` tree. Add split/navigate/resize actions. Update status derivation to Claude-only. |
| `Tempest/Session/SessionManager.swift` | Add `createShellSession(in:)` method |
| `Tempest/TempestApp.swift` | Add keyboard shortcuts for `⌘D`, `⌘]`, `⌘[`, `⌘Enter`, `⌘Ctrl+Arrow`, `⌘Shift+=` |

## Unchanged Files

`SidebarView.swift`, `ContentView.swift`, `WorkspaceManager.swift`, `VCSProvider.swift`, `JJProvider.swift`, `AppConfig.swift`, `TempestTerminalView.swift`, all model files except new `PaneNode.swift`.

---

## What's NOT in This Iteration

| Feature | Why deferred |
|---------|-------------|
| Horizontal splits | Adds complexity; vertical-only covers the primary wide-display use case |
| Layout persistence | Serialization complexity; `claude -c` resume is sufficient |
| Drag-to-reorder panes | Nice-to-have; keyboard shortcuts handle navigation |
| Max pane limit | Trust the user; no artificial limit needed |

---

## References

- [v1 design spec](2026-03-20-tempest-v1-design.md) — architecture, SessionManager, existing UI
- [Competitor research](../../competitor-feature-research.md) — multi-pane terminal requirements
- Visual mockups: `.superpowers/brainstorm/` directory
