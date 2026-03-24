# Activity Bubble: Hooks-Based Session Status

**Date:** 2026-03-22
**Status:** Approved

## Summary

Replace Tempest's binary alive/dead activity bubble with rich session status tracking using Claude Code's hook system. Hooks are injected per-session via the `--settings` CLI parameter, avoiding modification of user or project settings. A bundled Swift CLI binary sends hook events to Tempest over a Unix domain socket.

## Goals

- Show 3 semantic activity states: **working** (green), **needs input** (red), **idle** (gray)
- Inject hooks at launch time via `--settings` — no global settings modification
- Graceful degradation — if hooks fail, fall back to existing isAlive-based behavior
- Workspace-level aggregation: most urgent state wins (needs input > working > idle)

## Architecture

### Component Overview

```
Claude Session ──hook fires──→ tempest-hook (CLI) ──JSON──→ /tmp/tempest-{uid}.sock
                                                                    │
                                                           HookEventListener
                                                                    │
                                                         SessionActivityTracker
                                                                    │
                                                           PaneTab / SidebarView
```

### New Components

**tempest-hook** — Swift CLI binary, separate Xcode target, bundled in `Tempest.app/Contents/MacOS/`. Reads hook JSON from stdin, injects `event_type` (from CLI arg) and `pid` (from `$PPID`), sends enriched JSON to Tempest's Unix socket. Always exits 0 — never blocks Claude.

**HookEventListener** — Manages the Unix domain socket at `/tmp/tempest-{uid}.sock`. Accepts stream connections, parses JSON-line events, dispatches to SessionActivityTracker. Starts with app, cleans up stale socket on launch, stops on quit. Uses GCD/DispatchSource for async I/O.

**SessionActivityTracker** — Maps PIDs to `ActivityState` values. Updates state on each event. PaneTab observes its tracked PID's state. Runs a 30-second timer for PID liveness checks to clean stale sessions.

**HookSettingsBuilder** — Generates per-session JSON settings files. Writes to `/tmp/tempest-hooks-{uuid}.json` before Claude launch. Cleaned up on tab close and app quit.

### Modified Components

**SessionManager** — After building claude args, calls `HookSettingsBuilder.writeSettingsFile(socketPath:)` and appends `--settings /path/to/file` to the launch command.

**PaneTab** — Gains `activityState: ActivityState?` property. `nil` means no hook events received yet (falls back to isAlive-based display).

**WorkspaceStatus** — Gains `.working` (replaces `.running`) and `.needsInput` cases.

**derivedWorkspaceStatus** — Uses `ActivityState.min()` across alive Claude tabs for workspace-level aggregation. Falls back to existing isAlive logic when no hook data available.

**SidebarView / PaneView** — Updated color mappings for new states.

## Hook Configuration

Eight hooks registered via `--settings`, mirroring cc-focus's proven set:

| Hook Type | Matcher | Event Sent | → State |
|-----------|---------|------------|---------|
| SessionStart | — | session_start | working |
| SessionEnd | — | session_end | removed |
| UserPromptSubmit | — | user_prompt | working |
| PreToolUse | — | pre_tool_use | working |
| Stop | — | stop | idle |
| Notification | idle_prompt | idle_prompt | idle |
| Notification | permission_prompt | permission_prompt | needs input |
| PermissionRequest | — | permission_request | needs input |

Dual hooks for "needs input": `PermissionRequest` fires promptly (primary), `Notification/permission_prompt` fires with delay (backup).

## State Machine

```
                    session_start
  (no session) ─────────────────────→ working

  working ──── stop ────────────────→ idle
  working ──── permission_request ──→ needsInput
  idle ──────── user_prompt ────────→ working
  idle ──────── pre_tool_use ───────→ working
  needsInput ── user_prompt ────────→ working
  needsInput ── pre_tool_use ───────→ working
  any ───────── session_end ────────→ removed
```

### ActivityState Enum

```swift
enum ActivityState: Comparable {
    case needsInput  // priority 1 (most urgent)
    case working     // priority 2
    case idle        // priority 3
}
```

Conforms to `Comparable` so workspace aggregation is `states.min()`.

## Socket Protocol

- **Path:** `/tmp/tempest-{uid}.sock`
- **Type:** Stream socket (SOCK_STREAM)
- **Protocol:** One JSON object per connection, followed by newline, then close

### Event JSON

```json
{
  "event_type": "pre_tool_use",
  "pid": 42301,
  "session_id": "abc-123-def",
  "cwd": "/Users/me/tempest/workspaces/...",
  "tool_name": "Edit"
}
```

Fields injected by tempest-hook: `event_type` (CLI arg), `pid` (`$PPID`).
Fields from Claude's hook stdin: `session_id`, `cwd`, `transcript_path`, plus hook-specific fields.

## Settings File Format

Generated per session at `/tmp/tempest-hooks-{uuid}.json`:

```json
{
  "hooks": {
    "SessionStart": [{"type": "command", "command": "/path/to/Tempest.app/.../tempest-hook session_start"}],
    "SessionEnd": [{"type": "command", "command": "/path/to/Tempest.app/.../tempest-hook session_end"}],
    "UserPromptSubmit": [{"type": "command", "command": "/path/to/Tempest.app/.../tempest-hook user_prompt"}],
    "PreToolUse": [{"type": "command", "command": "/path/to/Tempest.app/.../tempest-hook pre_tool_use"}],
    "Stop": [{"type": "command", "command": "/path/to/Tempest.app/.../tempest-hook stop"}],
    "Notification": [
      {"type": "command", "matcher": "idle_prompt", "command": "/path/to/Tempest.app/.../tempest-hook idle_prompt"},
      {"type": "command", "matcher": "permission_prompt", "command": "/path/to/Tempest.app/.../tempest-hook permission_prompt"}
    ],
    "PermissionRequest": [{"type": "command", "command": "/path/to/Tempest.app/.../tempest-hook permission_request"}]
  }
}
```

Binary path resolved at runtime via `Bundle.main.executableURL`.

## Workspace-Level Aggregation

When multiple Claude sessions exist in a workspace, the sidebar bubble shows the most urgent state:

1. **needs input** (red) — highest priority
2. **working** (green)
3. **idle** (gray) — lowest priority

Example: 2 working + 1 needs input → bubble shows red.

## Error Handling

- **Socket unavailable:** tempest-hook exits 0 silently. Claude is never blocked.
- **Malformed JSON:** HookEventListener drops event, logs warning. No crash.
- **Claude crash (no session_end):** 30-second PID liveness check removes dead sessions. Existing onClose callback also handles this.
- **Temp settings file left behind:** Cleanup on tab close + app quit. Stale files in /tmp harmless.
- **Socket path collision:** Unlink stale socket on app launch before binding.
- **Graceful degradation:** No hook events = activityState stays nil = existing isAlive-based behavior.

## Testing Strategy

### Unit Tests
- ActivityState ordering / Comparable conformance
- SessionActivityTracker state transitions (all 8 event types)
- Workspace-level aggregation with multiple sessions
- HookSettingsBuilder JSON output correctness
- Event JSON parsing (valid, malformed, missing fields)

### Integration Tests
- HookEventListener socket lifecycle (bind, accept, parse, cleanup)
- tempest-hook binary: stdin → socket round-trip
- SessionManager launch command includes --settings

### Manual Tests
- Launch Claude session → verify green bubble during tool use
- Trigger permission prompt → verify red bubble
- Wait for Claude to finish → verify gray bubble
- Multiple sessions in one workspace → verify priority ordering
- Kill Claude process → verify cleanup and fallback

### Regression
- Existing tests continue to pass (isAlive-based logic preserved as fallback)
- No hook events = identical behavior to current app
