# Git Support for Tempest

**Date:** 2026-03-22
**Status:** Approved

## Overview

Tempest currently supports only Jujutsu (jj) as its VCS backend. This design adds native git support so Tempest can be used on repositories that only have git installed. Git worktrees serve as the workspace primitive, directly analogous to jj workspaces.

## Decisions

- **Approach:** Thin GitProvider implementing the existing `VCSProvider` protocol, shelling out to the `git` CLI (same pattern as `JJProvider`).
- **Detection priority:** `.jj` preferred over `.git` when both are present (existing behavior preserved).
- **Requirements change:** `git` + `claude` are required at onboarding. `jj` is optional -- shown as informational.
- **Branch handling:** Git workspace creation requires a branch. The user is prompted for a branch name, defaulting to the workspace name. JJProvider ignores the branch parameter for now.
- **Config:** New `gitPath` option in `config.json`, parallel to `jjPath`.

## 1. GitProvider

New file: `Tempest/VCS/GitProvider.swift`

A `final class GitProvider: VCSProvider, @unchecked Sendable` that mirrors JJProvider's structure.

### Operation Mapping

| VCSProvider method | Git command |
|---|---|
| `createWorkspace(name:at:branch:)` | `git worktree add <path> -b <branch>` |
| `listWorkspaceNames()` | `git worktree list --porcelain` (parse output) |
| `archiveWorkspace(_:)` | `git worktree remove --force <workspace.path.path>` |
| `diff(for:)` | `git diff` (in worktree directory) |
| `status(for:)` | `git log --oneline -5` (in worktree directory) |

### Key Details

- Initializer: `GitProvider(repoPath: URL, configuredGitPath: String? = nil)` -- takes an optional explicit git binary path from `AppConfig.gitPath`.
- The `configuredGitPath` is passed to `PathResolver.resolve(binary: "git", configuredPath: configuredGitPath)`.
- Uses `PathResolver` to find the `git` binary, respecting the configured path.
- The main worktree (repo root) is the equivalent of jj's "default" workspace.
- `archiveWorkspace` must not allow archiving the main worktree -- detect by comparing `workspace.path` to `repoPath`; throw a new `TempestError.cannotArchiveMainWorktree` if they match.
- `archiveWorkspace` uses `git worktree remove --force <workspace.path.path>` (the `--force` flag handles worktrees with untracked files). The path argument is always `workspace.path.path` (the filesystem path), not the branch name. Unlike `jj workspace forget`, `git worktree remove` deletes the working tree directory itself, so no separate `FileManager.removeItem` call is needed (unlike JJProvider's implementation).
- Private `runGit(args:in:)` method follows the same async `Process` pattern as JJProvider's `runJJ`. Throws `TempestError.gitNotFound` if the binary cannot be resolved.

### Parsing `git worktree list --porcelain`

The porcelain output format is a series of blocks separated by blank lines. Each block describes one worktree:

```
worktree /path/to/main-repo
HEAD abc123
branch refs/heads/main

worktree /path/to/linked-worktree
HEAD def456
branch refs/heads/feature-x
```

Parsing strategy:
- Split output on blank lines to get per-worktree blocks.
- The first block is always the main worktree. Return `"default"` as its name (to match jj's convention).
- For subsequent blocks, extract the branch name from the `branch refs/heads/<name>` line. Detached-HEAD worktrees emit a bare `detached` line instead of `branch` -- ignore this keyword (do not treat it as a branch name) and fall back to the last path component of the `worktree` line as the name.

`listWorkspaceNames()` returns `["default", "feature-x", ...]` -- the main worktree is always named `"default"`.

## 2. VCSProvider Protocol Changes

The `createWorkspace` signature gains a `branch` parameter:

```swift
protocol VCSProvider: Sendable {
    var vcsType: VCSType { get }
    func createWorkspace(name: String, at path: URL, branch: String?) async throws -> TempestWorkspace
    func listWorkspaceNames() async throws -> [String]
    func archiveWorkspace(_ workspace: TempestWorkspace) async throws
    func diff(for workspace: TempestWorkspace) async throws -> String
    func status(for workspace: TempestWorkspace) async throws -> String
}
```

- `JJProvider`: ignores the `branch` parameter (for now -- future PR support will use it). Returns `.jj` for `vcsType`.
- `GitProvider`: uses `branch`, defaulting to `name` if `nil`. Returns `.git` for `vcsType`.

### VCSType Enum

```swift
enum VCSType { case jj, git }
```

Added as a property on `VCSProvider`. Defined in `VCSProvider.swift` alongside the protocol.

## 3. VCSDetector & Error Changes

### VCSDetector.detect

Updated to accept `AppConfig` so it can pass `gitPath`/`jjPath` to providers:

```swift
static func detect(for repoPath: URL, config: AppConfig = AppConfig()) throws -> VCSProvider {
    let jjDir = repoPath.appendingPathComponent(".jj")
    if FileManager.default.fileExists(atPath: jjDir.path) {
        return JJProvider(repoPath: repoPath, configuredJJPath: config.jjPath)
    }

    let gitDir = repoPath.appendingPathComponent(".git")
    if FileManager.default.fileExists(atPath: gitDir.path) {
        return GitProvider(repoPath: repoPath, configuredGitPath: config.gitPath)
    }

    throw TempestError.notARepository(path: repoPath)
}
```

The detector does not check if the binary is installed. Errors surface at command time, consistent with existing JJProvider behavior.

Note: `JJProvider` initializer also gains `configuredJJPath: String? = nil` for symmetry, replacing its current hard-coded `nil` in the `resolve` call.

### TempestError

- **Remove:** `gitNotYetSupported` case.
- **Add:** `gitNotFound` case -- `"git binary not found. Install git or set gitPath in ~/.config/tempest/config.json."`
- **Add:** `cannotArchiveMainWorktree` case -- `"Cannot archive the main worktree."`
- **Keep:** `jjNotFound`, `notARepository`, all other cases.

## 4. AppConfig & Onboarding

### AppConfig

Add `gitPath: String?` property (default `nil`).

```json
{
  "workspaceRoot": "~/tempest/workspaces",
  "jjPath": null,
  "gitPath": null,
  "claudePath": null,
  "claudeArgs": ["--dangerously-skip-permissions"]
}
```

### OnboardingSheet

State changes:
- Add `@State private var gitFound = false`.
- Keep `@State private var jjFound = false` (now informational only).
- `checkBinaries()` resolves `git`, `jj`, and `claude` using the manager's config: `resolver.resolve(binary: "git", configuredPath: manager.config.gitPath)`, `resolver.resolve(binary: "jj", configuredPath: manager.config.jjPath)`, and `resolver.resolve(binary: "claude", configuredPath: manager.config.claudePath)`. This ensures user-configured paths are respected in the onboarding check.

UI changes:
- Three rows: `git`, `jj`, `claude`.
- `git` and `claude`: red X if missing, green check if found (blocking).
- `jj`: green check if found, gray/yellow "Not installed -- jj repositories won't be available" if missing (non-blocking).
- "Get Started" disabled condition changes from `checking || !jjFound || !claudeFound` to `checking || !gitFound || !claudeFound`.
- Welcome subtitle changes to VCS-agnostic text: "Parallel Claude Code sessions, each in their own workspace."

### BinaryCheckRow

Add an `optional: Bool = false` parameter. When `optional` is true and binary is not found, render with yellow/gray style and "Not installed" text instead of the red error style.

## 5. NewWorkspaceSheet UI Changes

- Query VCS type via `WorkspaceManager.vcsType(for:)`.
- If git: show "Branch name" text field below workspace name, defaulting to the workspace name. Auto-updates to match workspace name unless manually edited by the user (tracked via a `@State private var branchManuallyEdited = false` flag).
- If jj: no branch field (unchanged).

The `createWorkspace()` call in `NewWorkspaceSheet` must pass the branch value:
```swift
try await manager.createWorkspace(name: workspaceName, for: repo, branch: branchName)
```

### Branch name validation

The workspace name field keeps its existing validation (no `/\:*?"<>|. ` characters). The branch name field has separate validation that follows git ref naming rules: no `..`, no ASCII control characters, no `:`, no `\`, no spaces, no leading `.`. Slashes are allowed in branch names.

### WorkspaceManager.vcsType(for:)

```swift
func vcsType(for repo: SourceRepo) -> VCSType? {
    providers[repo.path]?.vcsType
}
```

Returns `nil` if the repo has no provider (shouldn't happen in practice).

### WorkspaceManager.createWorkspace

```swift
func createWorkspace(name: String, for repo: SourceRepo, branch: String? = nil) async throws
```

Passes `branch` through to `provider.createWorkspace(name:at:branch:)`.

### WorkspaceManager.addRepo

The existing call `VCSDetector.detect(for: path)` must be updated to `VCSDetector.detect(for: path, config: self.config)` so that user-configured `gitPath`/`jjPath` values from the manager's loaded config are passed through to the providers.

### WorkspaceManager.refreshWorkspaces

The existing logic special-cases the name `"default"` to map it to `repo.path` instead of a workspace root subdirectory. This works for both jj and git because `GitProvider.listWorkspaceNames()` returns `"default"` for the main worktree. No changes needed to `refreshWorkspaces`.

## 6. Testing

### New: GitProviderTests

Parallel to `JJProviderTests`. Test setup uses `git init` (no jj dependency). Must create at least one commit before creating worktrees (git requires a commit to exist).

Tests:
- `createWorkspace` -- verifies worktree creation at expected path with correct branch
- `listWorkspaceNames` -- verifies parsing of `git worktree list --porcelain`; main worktree returns as `"default"`
- `archiveWorkspace` -- verifies worktree removal and directory cleanup
- `archiveWorkspace` main worktree -- verifies failure with `cannotArchiveMainWorktree` error
- `diff` -- verifies `git diff` runs in worktree directory
- `status` -- verifies `git log --oneline -5` runs in worktree directory

### Updated: VCSDetectorTests

Existing tests (`testDetectsJJ`, `testJJPreferredOverGit`, `testThrowsForNonRepo`) compile without changes because the new `config:` parameter has a default value. However, the existing test `testDetectsGitOnly` (or equivalent) that expected `gitNotYetSupported` must be updated to expect a `GitProvider` return instead.

New/updated test cases:
- `.git`-only repo returns `GitProvider` (was: expected error -- this test is updated)
- `.jj` + `.git` repo returns `JJProvider` (existing test, unchanged)
- Neither throws `notARepository` (existing test, unchanged)

### WorkspaceManagerTests

Existing tests use `jj git init` which creates both `.jj` and `.git` directories; `VCSDetector` still returns `JJProvider` for these, so existing tests compile and pass without changes. The `createWorkspace` signature change is source-compatible because `branch` has a default value of `nil`. No changes needed to existing tests.

### Updated: JJProviderTests

The `createWorkspace` call sites must be updated to include the new `branch:` parameter (e.g., `provider.createWorkspace(name: name, at: path, branch: nil)`). The protocol method signature change is breaking for direct calls to the provider — Swift does not auto-supply missing labeled parameters on protocol methods. All other test methods are unchanged.

## Files Changed

| File | Action |
|---|---|
| `Tempest/VCS/GitProvider.swift` | **Create** |
| `Tempest/VCS/VCSProvider.swift` | Modify (add `branch` param, `VCSType` enum, `vcsType` property) |
| `Tempest/VCS/VCSDetector.swift` | Modify (return GitProvider for .git repos, accept config param) |
| `Tempest/VCS/JJProvider.swift` | Modify (add `branch` param, `vcsType` property, `configuredJJPath` init param) |
| `Tempest/Models/TempestError.swift` | Modify (remove `gitNotYetSupported`, add `gitNotFound` and `cannotArchiveMainWorktree`) |
| `Tempest/Config/AppConfig.swift` | Modify (add `gitPath`) |
| `Tempest/Views/OnboardingSheet.swift` | Modify (add `gitFound` state, three-row check, git required, jj optional) |
| `Tempest/Views/NewWorkspaceSheet.swift` | Modify (branch field for git repos, separate branch validation) |
| `Tempest/Workspace/WorkspaceManager.swift` | Modify (add `branch` param, `vcsType` helper, pass config to VCSDetector) |
| `TempestTests/VCS/GitProviderTests.swift` | **Create** |
| `TempestTests/VCS/VCSDetectorTests.swift` | Modify (update git-only test, add GitProvider assertion) |
| `TempestTests/VCS/JJProviderTests.swift` | Modify (add `branch: nil` to `createWorkspace` call sites) |
| `TempestTests/Workspace/WorkspaceManagerTests.swift` | No change (default `branch` param keeps existing calls valid) |
