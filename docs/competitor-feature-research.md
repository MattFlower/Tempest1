# Tempest - Competitor Feature Research

## Context

Tempest is a new iOS/macOS application for developing code using Claude Code. Two existing tools serve as primary inspiration: **Conductor** (by Melty Labs) and **Superset** (superset.sh). Both are parallel AI coding agent orchestrators. This document catalogs the features users love about each tool so we can decide which to include as Tempest requirements.

---

## Conductor by Melty Labs (conductor.build)

**What it is:** A macOS app for running multiple Claude Code agents in parallel with a polished GUI, git worktree isolation, and diff-first review workflow. YC-backed, free, Mac-only (Apple Silicon required).

### Features Users Love Most

| Category | Feature | Why Users Love It |
|----------|---------|-------------------|
| **Parallel Execution** | Run 5+ Claude Code agents simultaneously | Shifts from serial "wait-then-ask" to parallel "launch 5, review diffs, merge winners" |
| **Git Worktree Isolation** | Each agent gets its own isolated worktree | Zero merge conflicts between agents; automatic setup/teardown |
| **Diff-First Review** | Diff viewer (Cmd+D) shows only what changed | Review effort scales to changes, not repo size -- works the same for 100 or 10,000 files |
| **Dashboard** | Unified view of all agents with status columns (Active, Waiting, Needs You, Done) | Know at a glance what's happening across all parallel work |
| **Active Indicators** | Green pulsing dot on active sessions | Know the moment something finishes or needs attention |
| **Automated PR Creation** | Generate PRs directly from UI (Cmd+Shift+P) | Streamlines the path from agent work to merged code |
| **CI Checks Tab** | Tracks git status, deployments, CI actions, comments, user todos | Everything needed before merging in one place |
| **Linear Integration** | Start work on Linear issues directly | Bridges project management and agent execution |
| **Setup/Run/Archive Scripts** | Custom lifecycle scripts per workspace | Install deps, launch dev servers, clean up -- all configurable |
| **Port Allocation** | Automatic port assignment for concurrent dev servers | Multiple agents can run servers without conflicts |
| **Named Workspaces** | Workspaces named after cities | Memorable, distinct identifiers for parallel work |
| **Create from Multiple Sources** | Launch from PRs, branches, or Linear issues (Cmd+Shift+N) | Flexible starting points for new work |
| **Terminal Integration** | Click session card to jump to terminal; works with tmux, iTerm2, Warp | Seamless transition from overview to detail |
| **MCP Support** | Connect to external tools via Model Context Protocol | Extensible with external data sources and tools |
| **Existing Auth** | Uses your Claude Code API key/Pro/Max credentials | No extra billing or account setup |
| **Clean UI** | Praised for visual design and aesthetic | Manages complexity without cognitive overload |
| **Conductor.json** | Team config committed to git | Shared, reproducible workspace settings |
| **Spotlight Testing** | File watcher + checkpoint commits + sync to repo root | Experimental but enables hot-reload testing across worktrees |

### What Users Complain About / Want Improved

| Issue | Detail |
|-------|--------|
| **GitHub permissions too broad** | Requests full read-write account access -- major user complaint |
| **No local repo support** | Must clone from GitHub; can't use existing local checkouts |
| **Dependency reinstallation** | Each workspace installs deps from scratch (slow for large projects) |
| **Mac-only (Apple Silicon)** | No Windows, Linux, or Intel Mac support |
| **No message queuing** | Can't queue instructions while agent is running |
| **No plan mode** | Can't toggle between planning and execution mid-conversation |
| **Single-service testing** | Spotlight testing supports only one workspace at a time |
| **No multi-repo support** | Can't work across separate repos (frontend/backend) simultaneously |

---

## Superset (superset.sh)

**What it is:** An open-source IDE/terminal for running 10+ parallel AI coding agents. Agent-agnostic (Claude Code, Codex, Gemini, Cursor, etc.). Built by 3 ex-YC CTOs, YC S26. Open-source (Apache 2.0), cross-platform aspirations.

### Features Users Love Most

| Category | Feature | Why Users Love It |
|----------|---------|-------------------|
| **Parallel Execution** | Run 10+ agents simultaneously | "More than doubles productivity" per the team's own dogfooding |
| **Agent-Agnostic** | Works with any CLI agent (Claude Code, Codex, Gemini, Cursor, GitHub Copilot) | No vendor lock-in; use whatever agent fits the task |
| **Git Worktree Isolation** | Each agent gets its own branch + working directory | Agents can't step on each other; storage-efficient single .git database |
| **Built-in Diff Viewer** | Inspect and edit agent changes before merging | Review loop without leaving the tool |
| **Notifications** | Alerts when agent needs input or finishes | Don't have to poll -- get notified |
| **Deep IDE Linking** | Open any worktree in VS Code, Cursor, Xcode, JetBrains, Sublime | One click from Superset to your preferred editor |
| **Workspace Presets** | Automate env setup, dependency installation per workspace | Reproducible environment bootstrapping |
| **File Explorer** | Integrated file browser with syntax highlighting | Quick inspection without switching tools |
| **Port Forwarding** | Configure and manage multiple ports | Run multiple dev servers concurrently |
| **Session Persistence** | Closing laptop doesn't terminate sessions | Pick up where you left off |
| **API Key Control** | Use your own keys directly, no API proxying | No middleman markup, full cost transparency |
| **Zero Telemetry** | No data collection; code never leaves your machine | Privacy-first approach |
| **SSH Management** | Remote desktop and terminal integration | Work on remote machines |
| **MCP Server Support** | Connected Model Context Protocol servers | Extend agent capabilities |
| **Cross-Platform** | macOS primary, Windows/Linux in progress | Not locked to one OS |
| **Open Source** | Apache 2.0 license | Full transparency, community contributions, forkable |
| **Keyboard Shortcuts** | Cmd shortcuts for fast navigation | Power-user friendly |
| **"Just a Terminal"** | Doesn't wrap agents in custom UI; they run natively | Preserves the interactive feel of each agent |
| **Quick Context Switching** | Jump between tasks instantly | Manage attention across many parallel streams |

### What Users Complain About / Want Improved

| Issue | Detail |
|-------|--------|
| **Electron overhead** | Memory and CPU cost; not a native app |
| **macOS-focused** | Windows/Linux "untested" per README |
| **No issue tracker integration** | No Linear, Jira, or GitHub Issues connection |
| **Small team (3 engineers)** | Feature requests may move slowly |
| **No merge automation** | Manual merging of agent work back to main |

---

## Shared Themes: What Users Value Most

These patterns emerge across both tools and the broader parallel-agent ecosystem:

1. **Parallel agent execution** -- The core value prop. Run many agents at once instead of waiting serially.
2. **Git worktree isolation** -- The consensus isolation primitive. Lightweight, storage-efficient, no VM overhead.
3. **Diff-first review** -- Review what changed, not the whole repo. Critical for trusting agent output.
4. **Unified dashboard/monitoring** -- See all agents at a glance with status indicators.
5. **Notifications/alerts** -- Know when agents need attention without polling.
6. **Lifecycle scripts/presets** -- Automate environment setup per workspace.
7. **Port management** -- Run multiple dev servers without conflicts.
8. **IDE integration** -- Open agent work in your preferred editor.
9. **MCP support** -- Extend agent capabilities with external tools.
10. **Bring your own auth/keys** -- No extra billing layer; use existing credentials.
11. **Privacy/local execution** -- Code stays on your machine.
12. **Clean, focused UI** -- Manage complexity without cognitive overload.

---

## Unique Differentiators

### Conductor has but Superset doesn't:
- Linear integration (issue tracker)
- Automated PR creation from UI
- CI checks monitoring tab
- Named workspaces (city names)
- Conductor.json team config
- Spotlight testing (file watcher + checkpoint commits)

### Superset has but Conductor doesn't:
- Agent-agnostic (not limited to Claude Code)
- Cross-platform (not Mac-only)
- Open source (Apache 2.0)
- Zero telemetry
- Deep IDE linking (multiple editors)
- SSH/remote management
- Session persistence (survives laptop close)
- File explorer with syntax highlighting

---

## Proposed Next Step

Review the features above and decide which ones Tempest should include as requirements. Given Tempest is an iOS/macOS app for developing code with Claude Code, key decisions include:

1. Which platform(s) to target (macOS only? iOS too? Cross-platform?)
2. Whether to be agent-agnostic or Claude Code-specific
3. Which integrations to prioritize (Linear, GitHub, etc.)
4. Open source vs. closed source
5. Which unique differentiators to pursue beyond what Conductor and Superset offer
