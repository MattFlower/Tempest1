# PR Review Feature Design

**Date:** 2026-03-25
**Status:** Approved

## Overview

A toolbar button that sets up a complete PR review workspace in Tempest. The user provides a PR number, and Tempest creates a new workspace checked out on the PR's branch with a 3-pane layout: Shell (left) | Browser showing the GitHub PR page (middle) | Claude session (right).

## Requirements

- GitHub-only (no GitLab/other forge support)
- Uses `gh` CLI for GitHub API interaction (no direct REST API or OAuth)
- Infers the GitHub repo from the current repo's git remote
- Checks out the PR's branch directly (not rebased/merged)
- Auto-names the workspace: `pr-<number>-<title-slug>`
- Pre-splits into 3 panes: Shell | Browser | Claude
- Browser pane loads the PR's GitHub URL
- Claude session is a fresh session (no pre-prompting)

## Data Flow & Orchestration

When the user clicks "PR Review" and enters a PR number:

1. **Validate input** — ensure it's a number
2. **Resolve GitHub remote** — parse the current repo's git remote URL to get `owner/repo`
3. **Fetch PR metadata** — shell out: `gh pr view <number> --repo <owner/repo> --json title,headRefName,url`
4. **Generate workspace name** — slugify: `pr-<number>-<title-slug>` (truncated to reasonable length)
5. **Resolve SourceRepo** — find the `SourceRepo` in `WorkspaceManager.repos` that matches the currently selected workspace's repo (the coordinator receives this from the calling context, since the toolbar button is scoped to the active workspace's repo)
6. **Check for existing workspace** — scan `WorkspaceManager.workspaces` for any workspace whose name starts with `pr-<number>-`. If found, select it and stop here.
7. **Fetch the PR branch** — run `git fetch origin <headRefName>` in the repo's root directory to ensure the remote branch is available locally. This is needed because the PR branch may not exist locally yet.
8. **Create workspace** — use a modified `VCSProvider.createWorkspace()` that supports checking out an existing branch (see VCS Changes below)
9. **Attach pane recipe** — store a `PaneRecipe` on the newly created workspace (via `WorkspaceManager.paneRecipes[workspacePath]`) describing the desired initial layout: Shell | Browser (with PR URL) | Claude
10. **Select the new workspace** — switch to it in the sidebar, which causes `WorkspaceDetailView` to appear
11. **WorkspaceDetailView consumes the recipe** — on appear, if a `PaneRecipe` exists for this workspace, `WorkspaceDetailView` builds the 3-pane tree from it (creating the shell session, browser tab with PR URL, and Claude session) instead of the default single-pane shell. The recipe is consumed (deleted) after use.

Orchestrated by a new `PRReviewCoordinator` class. Errors at any step surface as alerts.

### Pane Recipe Pattern

The coordinator cannot directly create terminal views, browser tabs, or Claude sessions — those are owned by `WorkspaceDetailView` and its `SessionManager`. Instead, the coordinator writes a declarative `PaneRecipe` that describes what panes to create and how to configure them. `WorkspaceDetailView` reads and executes the recipe when the workspace first appears.

```
PaneRecipe:
  layout: .horizontal
  panes:
    - kind: .shell
    - kind: .browser, url: "https://github.com/owner/repo/pull/142"
    - kind: .claude
```

This keeps the existing ownership boundaries intact: `PRReviewCoordinator` handles the VCS/GitHub side, `WorkspaceDetailView` handles the UI/session side.

### VCS Changes: Checking Out an Existing Branch

The existing `VCSProvider.createWorkspace(name:path:branch:)` creates a **new** branch (`git worktree add <path> -b <branch>`). PR review needs to check out an **existing** remote branch instead.

**Git repos:** Add an `existingBranch` parameter (or a separate method) to `GitProvider` that runs `git worktree add <path> <branch>` (without `-b`) after the coordinator has fetched the remote branch. This checks out the existing branch into the new worktree.

**jj repos (co-located with git):** jj repos in Tempest are co-located with git (they have both `.jj` and `.git`). The `JJProvider.createWorkspace` currently ignores the branch parameter. For PR review, after creating the jj workspace, the coordinator runs `jj git fetch` followed by `jj new <branch>` in the new workspace to move it to the PR's branch. This works because jj tracks git branches in co-located repos.

**The coordinator handles the VCS difference:** `PRReviewCoordinator` checks the VCS type and uses the appropriate strategy. The VCS provider changes are minimal — just supporting checkout of an existing branch rather than creating a new one.

## UI Components

### Toolbar Button

A standalone "PR Review" button placed between "Split" and "Archive" in the `WorkspaceToolbar`. Visually distinct (accent color) to stand out from the other toolbar buttons. Uses an SF Symbol icon alongside the text.

### PR Number Input Sheet

A standard macOS sheet that slides down when the button is clicked (or `⌘⇧R` is pressed):

- Title: "PR Review"
- Subtitle: "Enter a pull request number to start reviewing"
- A text field with "#" prefix and placeholder "e.g. 142"
- Cancel and "Start Review" buttons
- "Start Review" is disabled until a valid number is entered

### Workspace Layout

The created workspace opens with a 3-pane horizontal split:

- **Left pane:** Shell terminal, working directory set to the workspace path on the PR branch
- **Middle pane:** Browser tab navigated to the GitHub PR URL
- **Right pane:** Fresh Claude session

## New Files

- `Tempest/PRReview/PRReviewCoordinator.swift` — Orchestrates the full flow: calls `gh`, parses response, creates workspace, attaches pane recipe
- `Tempest/PRReview/GitHubPRInfo.swift` — Model struct holding PR metadata (number, title, headRefName, url)
- `Tempest/PRReview/PRReviewSheet.swift` — SwiftUI sheet view with the PR number input field
- `Tempest/PRReview/PaneRecipe.swift` — Declarative description of a desired initial pane layout (used by coordinator, consumed by WorkspaceDetailView)

## Modified Files

- `Tempest/Views/WorkspaceDetailView.swift` — Add "PR Review" button to `WorkspaceToolbar`, wire up sheet presentation
- `Tempest/Workspace/WorkspaceManager.swift` — Add `paneRecipes` dictionary (`[String: PaneRecipe]`) keyed by workspace path, for the coordinator to store and `WorkspaceDetailView` to consume
- `Tempest/TempestApp.swift` — Add `⌘⇧R` keyboard shortcut for PR Review
- `Tempest/Config/PathResolver.swift` (or equivalent startup check) — Add `gh` to startup tool checks as optional/non-blocking
- `Tempest/VCS/GitProvider.swift` — Add support for creating a worktree on an existing branch (without `-b` flag)
- `Tempest/VCS/JJProvider.swift` — After workspace creation, support moving to an existing branch via `jj git fetch` + `jj new <branch>`
- `Tempest/VCS/VCSProvider.swift` — Update protocol to support existing-branch checkout (new parameter or method)

## Error Handling

| Step | Failure | User sees |
|------|---------|-----------|
| Input | Empty or non-numeric PR number | Inline validation — "Start Review" button disabled |
| `gh` not found | `PathResolver` can't find `gh` binary | Alert: "GitHub CLI (gh) not found. Install it with `brew install gh`" |
| `gh` not authenticated | `gh` returns auth error | Alert: "GitHub CLI not authenticated. Run `gh auth login` in a terminal" |
| PR doesn't exist | `gh pr view` returns not-found | Alert: "PR #123 not found in owner/repo" |
| Branch fetch fails | `git fetch origin <branch>` fails (network, auth) | Alert: "Could not fetch branch `feature-xyz` from remote: ..." |
| Branch checkout fails | VCS provider fails to create workspace | Alert: "Could not check out branch `feature-xyz`: ..." with underlying error |
| Workspace already exists | A workspace for this PR already exists | Switch to the existing workspace instead of creating a duplicate |

### Startup `gh` Check

- `gh` is checked on app startup alongside other CLI tools (jj, git, claude, etc.)
- The check is **non-blocking** — a warning, not an error — since the app works fine without it
- If `gh` is not found at startup, the "PR Review" button can be dimmed/disabled with a tooltip "Requires GitHub CLI (gh)"
- Clicking a disabled button still shows install instructions rather than silently doing nothing

## Keyboard Shortcut

- **`⌘⇧R`** — opens the PR Review sheet from anywhere in the app
- Added to `TempestApp.swift` global commands alongside existing shortcuts

## Decisions & Trade-offs

- **`gh` CLI over direct API:** Simplest approach, no OAuth/token management, user likely already has `gh` installed and authenticated. Can add direct API support later if needed.
- **Standalone toolbar button over menu item:** More discoverable since this is a primary workflow, worth the toolbar space.
- **No pre-prompting of Claude:** Keeps it simple — user directs the review themselves. Can add pre-prompting later if desired.
- **Duplicate detection:** Matches workspaces by name prefix `pr-<number>-`. Navigates to existing workspace rather than erroring, which is the least surprising behavior.
- **Pane recipe pattern:** The coordinator can't create UI elements directly (terminals, browser tabs, Claude sessions are owned by `WorkspaceDetailView`). A declarative `PaneRecipe` bridges this gap while respecting existing ownership boundaries.
