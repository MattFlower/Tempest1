# Session Persistence Design

**Date:** 2026-03-21
**Status:** Approved
**Requirement:** Competitor Feature Research #15 — Session Persistence

## Goal

When Tempest is closed and reopened, restore the full workspace state: pane layout, tab identity, and Claude Code sessions. The user should feel like they never left.

## Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Restore granularity | Layout + tab identity + session resume | Full experience — not just panes, but resuming Claude conversations |
| Resume failure behavior | Show error in tab with "Start New Session" button | Fail visibly, let the user decide |
| Save triggers | Every 30 seconds + on quit + on sleep | Survives crashes (mostly), not excessive I/O |
| State file location | `~/Library/Application Support/Tempest/session-state.json` | Separates app-managed state from human-editable config in `~/.config/tempest/` |
| Persistence scope | Per-workspace pane state | Each workspace remembers its own layout independently |
| Window frame | `NSWindow.setFrameAutosaveName` | Built-in macOS mechanism, zero-effort |
| Atomic writes | `Data.write(to:options:.atomic)` | Write-temp-then-rename pattern; atomic on APFS/HFS+ |
| Session ID capture | Read `~/.claude/sessions/{PID}.json` at save time | Claude Code maintains PID-to-session mapping on disk |
| Terminal scroll-back | Not preserved (future consideration) | Significant complexity for marginal value |
| Workspace identity key | Workspace path (not UUID) | UUIDs are regenerated each launch; path is the only stable identity |
| Resume CLI flag | `claude --resume <sessionID>` | Verified: `-r, --resume [value]` resumes by session ID |

## Prerequisites: libghostty-spm Change

libghostty's `TerminalViewState` does not currently expose the child process PID. A PID getter must be added to the libghostty-spm Swift wrapper before session ID capture can work.

**Required change:** Add a `childProcessID: pid_t?` computed property to `TerminalViewState` that reads the PID from the underlying Ghostty surface. The Ghostty C API likely tracks this internally; the Swift wrapper just needs to expose it.

**Fallback if PID exposure proves infeasible:** Scan all files in `~/.claude/sessions/` at save time, read each `{PID}.json`, and match sessions to tabs by `cwd`. This works for single-Claude-per-directory cases but cannot disambiguate multiple Claude sessions in the same directory.

## State Model

The persisted state is a Codable struct hierarchy mirroring the in-memory pane tree:

```
SessionState                              (top-level, one file)
├── version: Int                          // Schema version for future migration
├── savedAt: Date                         // For debugging; informational only
├── selectedWorkspacePath: String?        // Sidebar selection
└── workspaces: [String: WorkspacePaneState]   // Keyed by workspace path
    └── WorkspacePaneState
        ├── workspacePath: String
        └── paneTree: PaneNodeState
            ├── .leaf(PaneState)
            │   ├── tabs: [PaneTabState]
            │   │   ├── kind: .claude | .shell
            │   │   ├── label: String
            │   │   └── sessionID: String?      // Claude session ID for targeted resume
            │   └── selectedTabIndex: Int
            └── .split(children: [PaneNodeState], ratios: [CGFloat])
```

Key details:
- **Keyed by workspace path** — workspace paths are stable across restarts; UUIDs are not
- **No UUIDs persisted for panes/tabs** — new IDs are generated on restore since they're ephemeral identity
- **`workspacePath`** stored at the workspace level, not per-tab (all tabs in a workspace share the same path)
- **`sessionID`** stored for Claude tabs — looked up from `~/.claude/sessions/{PID}.json` at save time
- **`selectedTabIndex`** persisted as an integer index; translated to/from `selectedTabID: UUID?` in memory during save/restore
- **`version`** field enables future schema migration instead of discarding state on changes
- **Shell tabs** record only that a shell should be opened (start fresh on restore)

## In-Memory Model Change

`PaneTab` must gain a `processID: pid_t?` field, populated from `TerminalViewState.childProcessID` (the new libghostty-spm property). This is set after the terminal process launches and used at save time to look up the Claude session ID.

## SessionStateManager

A new `@Observable` class responsible for the save/load/restore lifecycle.

### Responsibilities

- **Save:** Serialize current pane trees from all workspaces → `SessionState` → atomic JSON write
- **Load:** Read JSON on launch → return `SessionState` for the app to reconstruct
- **Auto-save timer:** 30-second repeating timer + explicit save on `applicationWillTerminate` and `NSWorkspace.willSleepNotification`
- **Directory management:** Create `~/Library/Application Support/Tempest/` if needed

### Design Principles

- **Stateless serializer** — Does not own pane trees. Receives them at save time, returns data at load time. The views are the source of truth.
- **Save is fire-and-forget** — Timer grabs state, encodes, writes atomically. No UI blocking.
- **Load is synchronous on launch** — Called once during startup before views render.
- **Fault tolerant** — Missing or corrupt state file → app launches with empty state (same as today). Warning logged, no error shown.

## Session ID Capture

At save time, for each Claude tab:

1. Get the PID from `PaneTab.processID` (populated from `TerminalViewState.childProcessID`)
2. Read `~/.claude/sessions/{PID}.json`
3. Parse JSON: `{"pid": 20010, "sessionId": "e7889cc3-...", "cwd": "...", "startedAt": ...}`
4. Extract `sessionId` and store in `PaneTabState`

This is robust because:
- The file reflects the **current** session ID, even after `/resume` or `/clear` (Claude Code updates it)
- The file only exists while the process is alive — stale PIDs have no file
- No terminal output scraping needed

**Fallback:** If the PID file is missing at save time (process just exited), save the tab without a session ID. On restore, attempt `claude -c` as fallback or show the resume-failed error.

## Restore Flow

1. **App starts** → Load `session-state.json` from Application Support
2. **Workspaces load** → Match saved workspace paths against actual workspaces from `jj workspace list`
3. **For each matched workspace** → Rebuild the pane tree:
   - **Claude tabs** → Launch `claude --resume <sessionID>`. If resume fails, show error in tab with "Start New Session" button
   - **Shell tabs** → Start a fresh shell at the workspace path
   - **Split ratios** → Restored exactly as saved
   - **Selected tab** → Convert `selectedTabIndex` to the new tab's UUID for `selectedTabID`
4. **Orphaned state** → Saved workspace path no longer exists in `jj workspace list` → silently discard its state
5. **Selected workspace** → Restore sidebar selection by matching `selectedWorkspacePath`
6. **Window frame** → Handled automatically by `NSWindow.setFrameAutosaveName`
7. **First launch / missing state file** → Empty panes, same as today

## Error Handling

| Scenario | Behavior |
|----------|----------|
| Missing state file | Launch with empty state (first-run behavior) |
| Corrupt JSON / schema mismatch | Log warning, rename to `session-state.json.{timestamp}.corrupt`, launch with empty state |
| Workspace deleted while Tempest was closed | Silently discard that workspace's saved pane state |
| Claude session resume fails | Tab shows "Session could not be resumed" with "Start New Session" button |
| PID file missing at save time | Save tab without session ID; restore falls back to `claude -c` or error |
| Save fails (disk full, permissions) | Log error, skip this save cycle, next tick retries |
| Multiple Tempest instances | Last writer wins (not worth solving for a personal tool) |
| Force quit / kill -9 | Loses at most 30 seconds of layout changes (auto-save covers this) |

## Files to Create/Modify

**Dependency (libghostty-spm):**
- Add `childProcessID: pid_t?` property to `TerminalViewState`

**New:**
- `SessionStateManager.swift` — State models (Codable), save/load logic, auto-save timer, PID→session lookup

**Modified:**
- `TempestApp.swift` — Wire `NSWindow.setFrameAutosaveName`, trigger save on quit/sleep, load state on launch
- `WorkspaceDetailView.swift` — Accept restored pane state, expose current state for saving
- `PaneNode.swift` — Add `processID: pid_t?` to `PaneTab`
- `SessionManager.swift` — Support resuming by session ID via `claude --resume <sessionID>`
- `AppConfig.swift` — Fix existing `data.write()` to use `.atomic` option

## Relationship to Existing `Session` Model

The existing `Session` model (`Models/Session.swift`) tracks a single active session per workspace. The new persistence system tracks state per-tab, which is more granular. The `Session` model continues to serve its purpose for workspace-level status; the persistence layer does not replace it.

## Testing

- Unit tests for `SessionState` encode/decode round-trips
- Unit tests for PID → session ID lookup (with mock files)
- Unit tests for edge cases (missing file, corrupt JSON, orphaned workspaces)
- Unit tests for selectedTabIndex ↔ selectedTabID translation
- E2E test for save → load cycle

## Out of Scope

- Terminal scroll-back preservation (future consideration)
- Cross-instance state coordination
- Shell session resume (no mechanism exists; shells start fresh)
