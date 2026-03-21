# Tempest - Competitor Feature Research

## Context

Tempest is a native macOS application for developing code using Claude Code. Two existing tools serve as primary inspiration: **Conductor** (by Melty Labs) and **Superset** (superset.sh). Both are parallel AI coding agent orchestrators. This document catalogs the features users love about each tool and records decisions about which to include in Tempest.

---

## Decisions

Based on review of the competitor research, the following decisions have been made:

- **Platform:** Native macOS app (not Electron)
- **Agent scope:** Claude Code only (terminal-style, like Superset's approach). Anthropic increasingly requires their CLI for Max license usage.
- **Issue tracker:** GitHub (not Linear). Deep GitHub integration is a priority.
- **Audience:** Personal tool (single user, not team-oriented -- for now)
- **VCS:** Support both **git** and **jujutsu** (jj). This is a unique differentiator -- neither competitor supports jj.
- **Core philosophy:** Curate human attention and use human time wisely.

---

## Requirements (Derived from Competitor Research + Owner Input)

### Tier 1: Core (Build First)

These are the foundational features that make Tempest useful from day one.

| # | Requirement | Inspiration | Notes |
|---|-------------|-------------|-------|
| 1 | **Feature-based workspace organization** | Both | Sidebar showing each "feature" being worked on. Clicking a feature opens its workspace -- all terminals default to that worktree. Workspaces must be renamable. |
| 2 | **Parallel Claude Code sessions** | Both | Run multiple Claude Code CLI instances simultaneously, terminal-style. Sessions are organized within their parent workspace. |
| 3 | **VCS-based isolation (git + jujutsu)** | Both (worktrees) | Automatic worktree/workspace isolation. Must support both git worktrees and jujutsu workspaces natively. |
| 4 | **Diff-first review tool** | Both | High-quality diff viewer for reviewing agent output. This is central to "curating human attention" -- review what changed, not everything. |
| 5 | **Markdown plan review/markup** | Owner | View, annotate, and approve/reject markdown plans that Claude produces. Built-in markdown rendering with ability to add comments and edits inline. |
| 6 | **Unified dashboard** | Both | See all active sessions at a glance with status (Active, Waiting, Needs You, Done). |
| 7 | **Notifications/alerts** | Both | Know when a session needs input or finishes without polling. |
| 8 | **High-quality embedded terminal** | Superset | Terminal panes within the app. Must be good enough for Neovim (large monitor workflow on 52" 6K display). Investigate **Ghostty** -- has an alpha-level terminal API that may be suitable. |

### Tier 2: Essential Workflow

Features that make daily use smooth and efficient.

| # | Requirement | Inspiration | Notes |
|---|-------------|-------------|-------|
| 9 | **Local review environment** | Owner | Go beyond diffs -- comment on local changes and feed comments directly to Claude Code. Rendered markdown viewing with inline annotation. Code region selection with questions/suggestions. Support for inline diagrams/visualizations (e.g. Claude writes a quick diagram, Tempest renders it). |
| 10 | **GitHub integration** | Conductor | PR creation, CI checks monitoring, issue linking. PR approval/changes-requested notifications. No Linear. |
| 11 | **CLAUDE.md editor** | Owner | Easy editing of both project-level and user-level CLAUDE.md files from within the app. |
| 12 | **Easy rebase** | Owner | One-click rebase on origin/main. Git: rebase a single branch. Jujutsu: rebase a single branch or all branches. |
| 13 | **Lifecycle scripts** | Conductor | Setup/run/archive scripts per workspace for dependency installation, dev servers, cleanup. |
| 14 | **Port management** | Both | Automatic port allocation for concurrent dev servers. |
| 15 | **Session persistence** | Superset | Sessions survive app restart / laptop sleep. |
| 16 | **Keyboard-driven navigation** | Superset | Cmd shortcuts, power-user friendly. Essential for a Neovim user. |
| 17 | **Existing auth** | Both | Use existing Claude Code API key / Max credentials directly. |
| 18 | **Local repo support** | Competitor gap | Work with already-checked-out local repositories (addresses Conductor's biggest complaint). |

### Tier 3: Future / Experimental

Features to build after the core is solid. Focused on the "curate human attention" philosophy.

| # | Requirement | Inspiration | Notes |
|---|-------------|-------------|-------|
| 19 | **One-click skill installation** | Owner | Easy browsing and installation of Claude Code skills from within Tempest. |
| 20 | **Session history + search** | Owner | Searchable archive of all Claude sessions (inside Tempest or from Claude memory). Ripgrep-powered search to find past conversations. |
| 21 | **Session bookmarks** | Owner | Highlight and save portions of a Claude session for later reference. Integrates with session history. |
| 22 | **Settings UI** | Owner | Visual editor for user and project-level settings.json and settings.local.json files. |
| 23 | **MCP server management UI** | Owner | Visual interface for browsing, installing, configuring, and managing MCP servers. |
| 24 | **Integrated MCPs** | Both + Owner | Built-in MCP servers for extending Claude's capabilities within Tempest. |
| 25 | **Human-in-the-loop experiments** | Owner | Experimental workflows for smarter human involvement. Examples: Claude-initiated notifications ("done with Phase 1, continuing Phase 2"), explicit pause-and-ask patterns ("Library A won't work -- stop to discuss or find alternative?"), side-by-side alternative presentation, inline diagram rendering. |
| 26 | **Message queuing** | Competitor gap | Queue instructions for agents while they're busy. |
| 27 | **Automated PR workflows** | Conductor | One-click from agent output to merged PR. |
| 28 | **Spotlight-style testing** | Conductor | File watchers, checkpoint commits, hot-reload across workspaces. |

### Explicitly Not Including (For Now)

| Feature | Reason |
|---------|--------|
| Agent-agnostic support | Claude Code only for now |
| Linear integration | Don't use it |
| Cross-platform | Native macOS only |
| Team features | Personal tool |
| Open source | Personal tool, not a priority |
| Named workspaces (city names) | Workspaces will be renamable (Tier 1), but auto-generated city names specifically are not needed |

---

## Competitor Feature Details

### Conductor by Melty Labs (conductor.build)

**What it is:** A macOS app for running multiple Claude Code agents in parallel with a polished GUI, git worktree isolation, and diff-first review workflow. YC-backed, free, Mac-only (Apple Silicon required).

#### Features Users Love Most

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

#### What Users Complain About / Want Improved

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

### Superset (superset.sh)

**What it is:** An open-source IDE/terminal for running 10+ parallel AI coding agents. Agent-agnostic (Claude Code, Codex, Gemini, Cursor, etc.). Built by 3 ex-YC CTOs, YC S26. Open-source (Apache 2.0), cross-platform aspirations.

#### Features Users Love Most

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

#### What Users Complain About / Want Improved

| Issue | Detail |
|-------|--------|
| **Electron overhead** | Memory and CPU cost; not a native app |
| **macOS-focused** | Windows/Linux "untested" per README |
| **No issue tracker integration** | No Linear, Jira, or GitHub Issues connection |
| **Small team (3 engineers)** | Feature requests may move slowly |
| **No merge automation** | Manual merging of agent work back to main |

---

## Tempest's Unique Positioning

Tempest differentiates from both competitors in several ways:

1. **Jujutsu support** -- Neither competitor supports jj. This is a meaningful VCS innovation.
2. **Native macOS** -- Not Electron (Superset) or just "Mac app" -- truly native performance and UX.
3. **Human attention curation** -- The explicit design goal of respecting human time through smart review tools, markdown plan markup, local review with inline comments fed back to Claude, and eventually experimental human-in-the-loop workflows.
4. **Embedded Neovim workflow** -- High-quality terminal (potentially Ghostty-based) that supports running Neovim directly, designed for large-monitor power users.
5. **Local review environment** -- Neither competitor lets you comment on diffs locally and feed that directly to Claude. Combined with rendered markdown viewing, inline diagrams, and code region annotation, this goes well beyond a basic diff viewer.
6. **Plan review as first-class feature** -- Neither competitor has built-in markdown plan review/annotation. This bridges the gap between "plan mode" (which Conductor users request) and actual human review.
7. **Session memory** -- Searchable session history with bookmarks. No competitor offers this level of session recall.
8. **Local-first** -- Works with existing local checkouts (addresses Conductor's top complaint).
