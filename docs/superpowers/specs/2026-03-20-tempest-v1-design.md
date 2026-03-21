# Tempest v1 — Design Specification

**Date:** 2026-03-20
**Status:** Approved
**Scope:** jj-integrated parallel Claude Code orchestrator for macOS

---

## Overview

Tempest is a native macOS application for running multiple Claude Code CLI sessions in parallel, each isolated in its own jj workspace. It targets a single power user (the author) who works with Neovim on a 52" 6K display.

The v1 goal: open Tempest, point it at a local repo, spin up multiple jj workspaces, launch Claude Code in each, and manage the lifecycle — create, work, review, archive.

### Core Philosophy

- **Curate human attention** — review what changed, not everything
- **jj-native** — first-class jujutsu support, a unique differentiator
- **Personal tool** — optimize for one power user, not teams
- **Terminal quality matters** — Neovim and Claude Code must feel native

---

## Architecture

### Approach: Monolithic App

A single-process macOS app with clear internal module boundaries. No background daemon, no plugin system. Good internal structure without premature process-boundary or plugin-API overhead.

### Technology Stack

- **UI framework:** SwiftUI + AppKit hybrid — SwiftUI for dashboard/sidebar/settings, AppKit for terminal hosting and complex views
- **Terminal:** libghostty — MIT-licensed, Metal GPU rendering, Kitty keyboard protocol, synchronized rendering. Powers Ghostty (47.9k stars), OrbStack, and several direct competitors (cmux, Commander, Supacode). Best-in-class Neovim support on macOS.
- **Fallback terminal:** SwiftTerm — if libghostty proves too unstable (API is "public alpha"). Mature (6+ years, MIT), but lacks Kitty keyboard protocol and has known reflow bugs with Claude Code.
- **Build toolchain:** Xcode + Swift Package Manager. libghostty requires Zig toolchain for building from source.

### libghostty Integration

libghostty is integrated via the community `libghostty-spm` Swift Package (prebuilt xcframework). This avoids requiring the Zig toolchain for development. If SPM packaging proves problematic, fall back to git submodule + bridging header (the approach used by Ghostty itself).

**PTY ownership:** libghostty manages its own PTY internally — Tempest does not create a separate PTY and pipe data. Instead, Tempest configures a libghostty `Surface` with the command to run (`claude` or `claude -c` with args), the working directory (workspace path), and environment variables. libghostty handles process spawning, PTY I/O, and rendering. This is the same pattern used by Ghostty's macOS app and by cmux.

**Reference implementations:** cmux (AGPL-3.0, source available) is the closest analog to Tempest's use case — study its libghostty integration for Surface configuration, resize handling, and multi-surface management.

### Internal Modules

```
User action → UI Layer → WorkspaceManager → VCSProvider (for VCS ops)
                                           → SessionManager (for Claude Code)
                       ← state updates via ObservableObject/Combine
```

Four modules:

1. **VCSProvider** — Protocol abstracting version control operations. Auto-detects VCS by checking for `.jj` (→ JJProvider) then `.git` (→ GitProvider). Only `JJProvider` is implemented in v1.
2. **SessionManager** — Manages Claude Code processes. Spawns CLI via PTY, tracks process state, exposes lifecycle controls.
3. **WorkspaceManager** — Orchestrates the relationship between VCS workspaces and Claude Code sessions. A "workspace" in Tempest = a jj workspace + zero or more Claude Code sessions + metadata.
4. **UI Layer** — SwiftUI for sidebar/toolbar, AppKit for terminal views (libghostty).

---

## VCSProvider Protocol

### Interface

```swift
protocol VCSProvider {
    func createWorkspace(name: String, at path: URL) async throws -> Workspace
    func listWorkspaces() async throws -> [Workspace]
    func archiveWorkspace(_ workspace: Workspace) async throws
    func diff(for workspace: Workspace) async throws -> String  // Raw diff text
    func status(for workspace: Workspace) async throws -> String  // Raw status text
}
```

Designed around what Tempest needs, not around the full surface area of either VCS. Both jj workspaces and git worktrees can serve these operations even though the underlying mechanics differ.

### Data Models

```swift
struct SourceRepo {
    let path: URL              // Absolute path to the repo root
    let name: String           // Derived from directory name (display only)
    var provider: VCSProvider  // Reconstituted on load via detectProvider(for:)
}
// Note: repos.json persists only paths (array of strings). On app launch,
// Tempest reads the paths and calls detectProvider(for:) to populate each
// SourceRepo's provider field. SourceRepo itself is not serialized.

struct Workspace: Identifiable {
    let id: UUID
    let name: String           // User-editable display name
    let path: URL              // Absolute path to workspace directory
    let sourceRepo: URL        // Path to the source repo this workspace belongs to
    let createdAt: Date
    var status: WorkspaceStatus
    var activeSession: Session? // Currently running session, if any
}

enum WorkspaceStatus {
    case idle       // No session has been started
    case running    // Active Claude Code process
    case exited     // Last session terminated
    case error(String)  // Workspace is in an error state (e.g., directory deleted externally)
}

struct Session: Identifiable {
    let id: UUID
    let workspacePath: URL
    let startedAt: Date
    var processID: pid_t?      // nil if process has exited
    var exitCode: Int32?       // nil if still running
}
```

The `Workspace` model tracks one active session at a time. When a new session is started, it replaces the previous one (the old terminal scrollback is discarded). Session history tracking is deferred.

**Workspace naming:** When the user clicks "+ New Workspace," Tempest prompts with a text field for the workspace name. No auto-generated names — the user picks a meaningful name (e.g., "auth-refactor", "fix-tests"). The name must be a valid directory name and unique within the repo.

**Archive confirmation:** Archiving a workspace (⌘⌫) shows a confirmation dialog before deleting files, since this is destructive and irreversible.

### Auto-Detection

```swift
func detectProvider(for repoPath: URL) throws -> VCSProvider {
    if (repoPath/.jj).exists { return JJProvider(repo: repoPath) }
    if (repoPath/.git).exists { return GitProvider(repo: repoPath) }
    throw TempestError.notARepository(path: repoPath)
}
```

No manual VCS selection. User never chooses "jj" or "git" — Tempest figures it out. If the directory is not a repository (no `.jj` or `.git`), Tempest shows an error dialog: "This directory is not a jj or git repository."

### Future Considerations

The jj and git mental models diverge significantly for operations like PR creation:
- **Git:** workspace ≈ branch (1:1). "Create PR from this worktree" is unambiguous.
- **jj:** workspaces and bookmarks are orthogonal. PRs are tied to bookmarks, not workspaces.

This will require extending the protocol when PR features are added (Tier 2). The protocol approach still handles this better than the alternative — divergence is contained inside each provider rather than scattered across the app.

---

## JJProvider — Workspace Lifecycle

Wraps the `jj` CLI. All jj interaction is through shelling out to the `jj` binary (path configurable, defaults to `$PATH`).

**PATH resolution for GUI apps:** macOS GUI apps launched from the Dock do not inherit the user's shell `$PATH`. Tempest resolves binary paths by: (1) checking the explicit config path (`jjPath`, `claudePath`), then (2) running a login shell to capture the user's PATH (`/bin/zsh -l -c 'echo $PATH'`) on app startup and caching the result. This ensures Homebrew, Nix, and other user-installed binaries are found.

### Operations

| Operation | jj command | Notes |
|-----------|-----------|-------|
| Create workspace | `jj workspace add <path> --name <name>` | Path: `<workspaceRoot>/<repo-slug>/<name>/`. Repo slug is derived from the absolute path to avoid collisions (e.g., `~/code/app` → `code-app`, `~/other/app` → `other-app`). |
| List workspaces | `jj workspace list` | Parsed from jj output for the source repo |
| Archive workspace | `jj workspace forget <name>` + delete directory | Forgets workspace, removes files. Branch history stays in repo. |
| Diff | `jj diff` (in workspace dir) | Working copy diff for display |
| Status | `jj log` / `jj status` (in workspace dir) | Current change, bookmarks, parent info |

### Design Decisions

- **Source repo tracking:** When you point Tempest at a repo (e.g., `~/code/Tempest`), it becomes a "source repo." Source repos are persisted as a list in `~/.config/tempest/repos.json` — an array of absolute paths. Users add repos via File → Open Repository (⌘O), which presents a directory picker. The sidebar lists all registered repos and their workspaces. Repos can be removed from the sidebar (right-click → Remove) without affecting the repo on disk.
- **CLI output parsing:** Use `jj`'s `--template` flag for structured output where available, rather than parsing human-readable text.
- **Error handling:** If `jj` isn't installed or the binary path is wrong, Tempest shows a clear setup error — not a crash.
- **Async execution:** All CLI calls run on a background thread via Swift async/await. The UI never blocks on a jj command.
- **jj backend:** The user runs `jj git init` (not `--colocate`). The main repo has a `.git` directory managed by jj internally. Workspaces created by `jj workspace add` do NOT have a `.git` directory — they are pure jj working copies.

---

## SessionManager — Claude Code Process Management

### Session Lifecycle

1. **Spawn** — `SessionManager.start(in: workspaceDir)` forks a PTY, launches `claude` with configured args in the workspace directory. The PTY connects to a libghostty `Surface` for rendering.
2. **Running** — Session is live. User interacts via terminal view. Process is monitored for exit.
3. **Exited** — Claude process terminates. Terminal view remains with scrollback for review. Workspace is still active — user can start a new session.

### Session Modes

Two explicit user-triggered modes for starting a session:

- **New Session** — launches `claude <configuredArgs>` (fresh conversation)
- **Resume Session** — launches `claude -c <configuredArgs>` (continue last conversation)

Resume is always available as a manual action regardless of whether Tempest detects a prior session. This supports the workflow where the user works in a workspace outside of Tempest and wants to pick up that conversation.

### State Detection

For v1, two states: **Running** (process alive) or **Exited** (process terminated). Finer-grained states like "Waiting for input" are a UI nicety for later.

### One Session Per Workspace

A workspace tracks one session at a time. Starting a new session replaces the previous one (old scrollback is discarded). Session history tracking is deferred — for v1, the simple model is sufficient.

### Session Persistence

If Tempest quits, running Claude processes are terminated. On restart, workspaces with a previously-active session show a "Resume" option that launches `claude -c`. Workspaces survive restart (they're just directories); sessions are resumed via `claude -c`, not by restoring the PTY.

### Default Claude Arguments

Configured in `config.json` as `claudeArgs`. Applied to every `claude` invocation. Example: `["--dangerously-skip-permissions"]`.

---

## Configuration

Single JSON config file at `~/.config/tempest/config.json`:

```json
{
  "workspaceRoot": "~/tempest/workspaces",
  "jjPath": null,
  "claudePath": null,
  "claudeArgs": []
}
```

| Field | Default | Notes |
|-------|---------|-------|
| `workspaceRoot` | `~/tempest/workspaces` | Workspace directories created as `<root>/<repo-name>/<workspace-name>/` |
| `jjPath` | `null` (use `$PATH`) | Override path to `jj` binary |
| `claudePath` | `null` (use `$PATH`) | Override path to `claude` binary |
| `claudeArgs` | `[]` | Default arguments for every `claude` invocation |

No settings UI in v1 — it's a JSON file. If the file doesn't exist on first launch, Tempest creates it with defaults.

### First-Run Onboarding

On first launch (no config file exists), Tempest:

1. Creates `~/.config/tempest/config.json` with defaults
2. Shows a welcome sheet with:
   - A directory picker to set the workspace root (pre-filled with `~/tempest/workspaces`)
   - Validation that `jj` and `claude` are found on PATH (with clear error messages and a link to install instructions if not)
   - A "Get Started" button that opens the File → Open Repository picker

### Error Handling

Errors from VCS operations and process management are displayed as:
- **Inline errors** for workspace-scoped failures (e.g., "Failed to create workspace: name already exists") — shown as a banner at the top of the workspace view
- **Alert dialogs** for app-level failures (e.g., "jj binary not found") — shown once with guidance on how to fix

---

## UI Structure

### Layout: Sidebar + Main

SwiftUI for layout and navigation, AppKit for terminal views via libghostty.

### Sidebar (SwiftUI)

- Lists source repos opened in Tempest
- Under each repo, lists its workspaces
- Each workspace shows a status indicator:
  - Green pulsing dot: has active (running) session
  - Amber dot: session exited
  - Dim dot: idle (no session)
- Active workspace highlighted with left accent bar
- Workspace names are editable (click to rename)
- Bottom: "+ New Workspace" button
- Collapsible via `Cmd+\`

### Main Area

Depends on sidebar selection:

- **Workspace selected → Workspace view:**
  - **Toolbar (SwiftUI):** Workspace name, status badge, action buttons — New Session, Resume, Archive (⌘⌫)
  - **Terminal pane (AppKit/libghostty):** The active Claude Code session. Full terminal with Neovim support. Takes up most of the screen.

### Keyboard Navigation

| Shortcut | Action |
|----------|--------|
| `⌘1/2/3...` | Jump to workspace by position |
| `⌘N` | New workspace |
| `⌘O` | Open repository |
| `⌘T` | New session in current workspace |
| `⌘\` | Toggle sidebar |
| `⌘⌫` | Archive workspace |

### Planned Extensions (Not v1)

- **Dashboard view:** Grid/list of all workspaces across repos with status cards. Deferred to avoid scope creep.
- **Multiple terminal panes:** Split or tabbed terminals within a workspace — one for Claude, others for ad-hoc shell (jj commands, Neovim, etc.). libghostty supports multiple `Surface` instances, so no architectural blocker. Pane management UI deferred.

---

## Project Structure

```
Tempest/
├── TempestApp.swift              # App entry point, window setup
├── Config/
│   └── AppConfig.swift           # Reads/writes ~/.config/tempest/config.json and repos.json
├── Models/
│   ├── SourceRepo.swift          # Source repo reference (path, name, provider)
│   ├── Workspace.swift           # Workspace model (name, path, status, session, repo)
│   └── Session.swift             # Session model (process ID, state, timestamps)
├── VCS/
│   ├── VCSProvider.swift         # Protocol: createWorkspace, listWorkspaces, etc.
│   └── JJProvider.swift          # jj CLI wrapper, implements VCSProvider
├── Session/
│   └── SessionManager.swift      # Spawns/tracks Claude Code processes via PTY
├── Workspace/
│   └── WorkspaceManager.swift    # Orchestrates VCS + sessions, app-level state
├── Terminal/
│   └── TerminalView.swift        # AppKit NSViewRepresentable wrapping libghostty Surface
├── Views/
│   ├── SidebarView.swift         # Repo/workspace tree
│   ├── WorkspaceView.swift       # Terminal + toolbar for a workspace
│   └── ContentView.swift         # Main split view (sidebar + detail)
└── Tempest.entitlements
```

---

## What's NOT in v1

| Feature | Why deferred |
|---------|-------------|
| Dashboard view | Nice-to-have, not needed for core workflow |
| Multi-pane terminals | Can open a separate terminal window for now |
| Diff viewer | Tier 1 requirement, but core workflow works without it initially. Will be one of the first additions after v1. |
| Markdown plan review/markup | Tier 1 requirement (#5). Deferred because it requires the diff viewer and annotation infrastructure to be useful. Important personal priority — planned for the iteration immediately following diff viewer. |
| Git support (`GitProvider`) | jj-only for now; protocol is ready for it |
| PR creation / GitHub integration | Tier 2; requires careful protocol design for jj vs git |
| CLAUDE.md management | User manages manually for now |
| Settings UI | JSON file is fine for a power user |
| Notifications | Useful but not blocking |
| Session persistence (PTY restore) | `claude -c` handles resume well enough |

---

## References

- [Competitor feature research](/docs/competitor-feature-research.md)
- [Terminal library research](/docs/terminal-library-research.md) — libghostty vs SwiftTerm analysis
- Layout mockup: `.superpowers/brainstorm/` directory