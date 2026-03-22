# Git Support Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add native git support to Tempest so it works on repos with only git installed, using git worktrees as the workspace primitive.

**Architecture:** A new `GitProvider` implementing the existing `VCSProvider` protocol, shelling out to the `git` CLI the same way `JJProvider` shells out to `jj`. `VCSDetector` updated to return `GitProvider` for `.git`-only repos. Onboarding changed to require `git` instead of `jj`.

**Tech Stack:** Swift 6.0, SwiftUI, macOS 14.0+, XCTest, XcodeGen

**Spec:** `docs/superpowers/specs/2026-03-22-git-support-design.md`

**Build command:** `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`

**Test command:** `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests 2>&1 | tail -40`

---

## File Structure

| File | Action | Responsibility |
|---|---|---|
| `Tempest/VCS/VCSProvider.swift` | Modify | Add `VCSType` enum, `vcsType` property, `branch` param |
| `Tempest/Models/TempestError.swift` | Modify | Remove `gitNotYetSupported`, add `gitNotFound` + `cannotArchiveMainWorktree` |
| `Tempest/Config/AppConfig.swift` | Modify | Add `gitPath: String?` |
| `Tempest/VCS/JJProvider.swift` | Modify | Add `configuredJJPath` init param, `branch` param, `vcsType` |
| `Tempest/VCS/VCSDetector.swift` | Modify | Return `GitProvider` for `.git`, accept `config` param |
| `Tempest/Workspace/WorkspaceManager.swift` | Modify | Add `branch` param, `vcsType` helper, pass config |
| `Tempest/VCS/GitProvider.swift` | Create | Full git worktree VCS implementation |
| `Tempest/Views/OnboardingSheet.swift` | Modify | Three-row binary check, git required, jj optional |
| `Tempest/Views/NewWorkspaceSheet.swift` | Modify | Branch field for git repos |
| `TempestTests/VCS/JJProviderTests.swift` | Modify | Add `branch: nil` to `createWorkspace` calls |
| `TempestTests/VCS/VCSDetectorTests.swift` | Modify | Git-only test returns `GitProvider` |
| `TempestTests/VCS/GitProviderTests.swift` | Create | Full git provider test suite |

---

## Task 1: Update VCSProvider protocol and TempestError

Foundation changes that everything else depends on.

**Files:**
- Modify: `Tempest/VCS/VCSProvider.swift` (lines 1-10)
- Modify: `Tempest/Models/TempestError.swift` (lines 1-31)

- [ ] **Step 1: Update VCSProvider.swift**

Replace the entire file with:

```swift
import Foundation

enum VCSType {
    case jj, git
}

protocol VCSProvider: Sendable {
    var vcsType: VCSType { get }
    func createWorkspace(name: String, at path: URL, branch: String?) async throws -> TempestWorkspace
    func listWorkspaceNames() async throws -> [String]
    func archiveWorkspace(_ workspace: TempestWorkspace) async throws
    func diff(for workspace: TempestWorkspace) async throws -> String
    func status(for workspace: TempestWorkspace) async throws -> String
}
```

- [ ] **Step 2: Update TempestError.swift**

Replace the entire file with:

```swift
import Foundation

enum TempestError: LocalizedError {
    case notARepository(path: URL)
    case jjNotFound
    case gitNotFound
    case claudeNotFound
    case cannotArchiveMainWorktree
    case workspaceAlreadyExists(name: String)
    case workspaceNotFound(name: String)
    case commandFailed(command: String, exitCode: Int32, stderr: String)

    var errorDescription: String? {
        switch self {
        case .notARepository(let path):
            return "'\(path.path)' is not a jj or git repository."
        case .jjNotFound:
            return "jj binary not found. Install jj or set jjPath in ~/.config/tempest/config.json."
        case .gitNotFound:
            return "git binary not found. Install git or set gitPath in ~/.config/tempest/config.json."
        case .claudeNotFound:
            return "claude binary not found. Install Claude Code or set claudePath in ~/.config/tempest/config.json."
        case .cannotArchiveMainWorktree:
            return "Cannot archive the main worktree."
        case .workspaceAlreadyExists(let name):
            return "Workspace '\(name)' already exists."
        case .workspaceNotFound(let name):
            return "Workspace '\(name)' not found."
        case .commandFailed(let command, let exitCode, let stderr):
            return "Command '\(command)' failed (exit \(exitCode)): \(stderr)"
        }
    }
}
```

- [ ] **Step 3: Commit**

```bash
jj describe -m "refactor: update VCSProvider protocol and TempestError for git support"
jj new
```

---

## Task 2: Update AppConfig and JJProvider

Add `gitPath` config and update `JJProvider` to match the new protocol.

**Files:**
- Modify: `Tempest/Config/AppConfig.swift` (lines 3-7 properties, lines 25-31 init)
- Modify: `Tempest/VCS/JJProvider.swift` (lines 1-98)

- [ ] **Step 1: Add `gitPath` to AppConfig**

In `Tempest/Config/AppConfig.swift`, add `gitPath` property after `jjPath`:

Change line 5-7 from:
```swift
    var jjPath: String?
    var claudePath: String?
    var claudeArgs: [String]
```
to:
```swift
    var jjPath: String?
    var gitPath: String?
    var claudePath: String?
    var claudeArgs: [String]
```

And in `init()` (line 28-30), add `self.gitPath = nil` after `self.jjPath = nil`:

Change:
```swift
        self.jjPath = nil
        self.claudePath = nil
```
to:
```swift
        self.jjPath = nil
        self.gitPath = nil
        self.claudePath = nil
```

- [ ] **Step 2: Update JJProvider to match new protocol**

Replace the entire `Tempest/VCS/JJProvider.swift` with:

```swift
import Foundation

final class JJProvider: VCSProvider, @unchecked Sendable {
    let repoPath: URL
    let vcsType: VCSType = .jj
    private let pathResolver = PathResolver()
    private let configuredJJPath: String?

    init(repoPath: URL, configuredJJPath: String? = nil) {
        self.repoPath = repoPath
        self.configuredJJPath = configuredJJPath
    }

    func createWorkspace(name: String, at path: URL, branch: String?) async throws -> TempestWorkspace {
        try await runJJ(
            args: ["workspace", "add", path.path, "--name", name],
            in: repoPath
        )
        return TempestWorkspace(name: name, path: path, sourceRepo: repoPath)
    }

    func listWorkspaceNames() async throws -> [String] {
        let output = try await runJJ(
            args: ["workspace", "list"],
            in: repoPath
        )
        // jj workspace list output format: "name: <change-id> <description>"
        return output.split(separator: "\n").compactMap { line in
            let name = String(line.prefix(while: { $0 != ":" })).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
    }

    func archiveWorkspace(_ workspace: TempestWorkspace) async throws {
        try await runJJ(
            args: ["workspace", "forget", workspace.name],
            in: repoPath
        )
        if FileManager.default.fileExists(atPath: workspace.path.path) {
            try FileManager.default.removeItem(at: workspace.path)
        }
    }

    func diff(for workspace: TempestWorkspace) async throws -> String {
        try await runJJ(args: ["diff"], in: workspace.path)
    }

    func status(for workspace: TempestWorkspace) async throws -> String {
        try await runJJ(args: ["log", "--limit", "5"], in: workspace.path)
    }

    // MARK: - Private

    @discardableResult
    private func runJJ(args: [String], in directory: URL) async throws -> String {
        let jjPath: String
        do {
            jjPath = try pathResolver.resolve(binary: "jj", configuredPath: configuredJJPath)
        } catch {
            throw TempestError.jjNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: jjPath)
                process.arguments = args
                process.currentDirectoryPath = directory.path

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()

                    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                    process.waitUntilExit()

                    let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                    let stderr = String(data: stderrData, encoding: .utf8) ?? ""

                    if process.terminationStatus != 0 {
                        continuation.resume(throwing: TempestError.commandFailed(
                            command: "jj \(args.joined(separator: " "))",
                            exitCode: process.terminationStatus,
                            stderr: stderr
                        ))
                    } else {
                        continuation.resume(returning: stdout)
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
```

Key changes from original:
- Added `vcsType` property (`.jj`)
- Added `configuredJJPath` init parameter (replaces hard-coded `nil` in `resolve` call)
- `createWorkspace` now accepts `branch: String?` (ignored for jj)
- `resolve` call uses `configuredJJPath` instead of `nil`

- [ ] **Step 3: Update JJProviderTests for new createWorkspace signature**

In `TempestTests/VCS/JJProviderTests.swift`, update three `createWorkspace` call sites to include the new `branch:` parameter:

Line 50 — change:
```swift
        let workspace = try await provider.createWorkspace(name: "test-feature", at: wsPath)
```
to:
```swift
        let workspace = try await provider.createWorkspace(name: "test-feature", at: wsPath, branch: nil)
```

Line 60 — change:
```swift
        _ = try await provider.createWorkspace(name: "list-test", at: wsPath)
```
to:
```swift
        _ = try await provider.createWorkspace(name: "list-test", at: wsPath, branch: nil)
```

Line 71 — change:
```swift
        let workspace = try await provider.createWorkspace(name: "to-archive", at: wsPath)
```
to:
```swift
        let workspace = try await provider.createWorkspace(name: "to-archive", at: wsPath, branch: nil)
```

- [ ] **Step 4: Build to verify compilation**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: BUILD SUCCEEDED (app target compiles with updated protocol + JJProvider)

Run: `xcodebuild build-for-testing -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: BUILD SUCCEEDED (test target compiles with updated call sites)

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat: add gitPath config and update JJProvider for new protocol"
jj new
```

---

## Task 3: Create GitProvider, update VCSDetector and WorkspaceManager

Create the GitProvider and wire up detection and workspace management together so the build stays green.

**Files:**
- Create: `Tempest/VCS/GitProvider.swift`
- Modify: `Tempest/VCS/VCSDetector.swift` (lines 1-20)
- Modify: `Tempest/Workspace/WorkspaceManager.swift` (lines 39-40, 65-77)

- [ ] **Step 1: Update VCSDetector**

Replace the entire `Tempest/VCS/VCSDetector.swift` with:

```swift
import Foundation

enum VCSDetector {
    /// Auto-detect VCS for a repository directory.
    /// Checks for .jj first (preferred), then .git.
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
}
```

- [ ] **Step 2: Create GitProvider.swift**

Create `Tempest/VCS/GitProvider.swift` with:

```swift
import Foundation

final class GitProvider: VCSProvider, @unchecked Sendable {
    let repoPath: URL
    let vcsType: VCSType = .git
    private let pathResolver = PathResolver()
    private let configuredGitPath: String?

    init(repoPath: URL, configuredGitPath: String? = nil) {
        self.repoPath = repoPath
        self.configuredGitPath = configuredGitPath
    }

    func createWorkspace(name: String, at path: URL, branch: String?) async throws -> TempestWorkspace {
        let branchName = branch ?? name
        try await runGit(
            args: ["worktree", "add", path.path, "-b", branchName],
            in: repoPath
        )
        return TempestWorkspace(name: name, path: path, sourceRepo: repoPath)
    }

    func listWorkspaceNames() async throws -> [String] {
        let output = try await runGit(
            args: ["worktree", "list", "--porcelain"],
            in: repoPath
        )
        return parseWorktreeList(output)
    }

    func archiveWorkspace(_ workspace: TempestWorkspace) async throws {
        guard workspace.path != repoPath else {
            throw TempestError.cannotArchiveMainWorktree
        }
        try await runGit(
            args: ["worktree", "remove", "--force", workspace.path.path],
            in: repoPath
        )
    }

    func diff(for workspace: TempestWorkspace) async throws -> String {
        try await runGit(args: ["diff"], in: workspace.path)
    }

    func status(for workspace: TempestWorkspace) async throws -> String {
        try await runGit(args: ["log", "--oneline", "-5"], in: workspace.path)
    }

    // MARK: - Parsing

    /// Parse `git worktree list --porcelain` output into workspace names.
    ///
    /// Format: blocks separated by blank lines, each starting with `worktree <path>`.
    /// First block = main worktree (returned as "default").
    /// Subsequent blocks: branch name from `branch refs/heads/<name>`, or
    /// last path component of worktree path if detached.
    /// The `detached` keyword line should be ignored (not treated as a branch name).
    func parseWorktreeList(_ output: String) -> [String] {
        let blocks = output.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var names: [String] = []

        for (index, block) in blocks.enumerated() {
            if index == 0 {
                names.append("default")
                continue
            }

            let lines = block.split(separator: "\n").map(String.init)

            // Look for "branch refs/heads/<name>"
            if let branchLine = lines.first(where: { $0.hasPrefix("branch refs/heads/") }) {
                let branchName = String(branchLine.dropFirst("branch refs/heads/".count))
                names.append(branchName)
            } else {
                // Detached HEAD — use last path component of worktree path
                if let worktreeLine = lines.first(where: { $0.hasPrefix("worktree ") }) {
                    let path = String(worktreeLine.dropFirst("worktree ".count))
                    let lastComponent = URL(fileURLWithPath: path).lastPathComponent
                    names.append(lastComponent)
                }
            }
        }

        return names
    }

    // MARK: - Private

    @discardableResult
    private func runGit(args: [String], in directory: URL) async throws -> String {
        let gitPath: String
        do {
            gitPath = try pathResolver.resolve(binary: "git", configuredPath: configuredGitPath)
        } catch {
            throw TempestError.gitNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: gitPath)
                process.arguments = args
                process.currentDirectoryPath = directory.path

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()

                    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                    process.waitUntilExit()

                    let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                    let stderr = String(data: stderrData, encoding: .utf8) ?? ""

                    if process.terminationStatus != 0 {
                        continuation.resume(throwing: TempestError.commandFailed(
                            command: "git \(args.joined(separator: " "))",
                            exitCode: process.terminationStatus,
                            stderr: stderr
                        ))
                    } else {
                        continuation.resume(returning: stdout)
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
```

- [ ] **Step 3: Update WorkspaceManager**

In `Tempest/Workspace/WorkspaceManager.swift`, make three changes:

**Change 1:** Update `addRepo` (line 40) to pass config:

```swift
    func addRepo(at path: URL) async throws {
        let provider = try VCSDetector.detect(for: path, config: self.config)
        let repo = SourceRepo(path: path)
        repos.append(repo)
        providers[path] = provider

        try await refreshWorkspaces(for: repo)

        saveRepoList()
    }
```

**Change 2:** Update `createWorkspace` (line 65) to accept and pass `branch`:

```swift
    func createWorkspace(name: String, for repo: SourceRepo, branch: String? = nil) async throws {
        guard let provider = providers[repo.path] else { return }

        let wsRoot = URL(fileURLWithPath: config.workspaceRoot)
            .appendingPathComponent(repo.slug)
            .appendingPathComponent(name)

        // Ensure the parent directory exists
        let parentDir = wsRoot.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let workspace = try await provider.createWorkspace(name: name, at: wsRoot, branch: branch)
        workspaces.append(workspace)
    }
```

**Change 3:** Add `vcsType(for:)` helper after `selectedWorkspace` (after line 119):

```swift
    func vcsType(for repo: SourceRepo) -> VCSType? {
        providers[repo.path]?.vcsType
    }
```

- [ ] **Step 4: Build to verify compilation**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
jj describe -m "feat: add GitProvider, update VCSDetector and WorkspaceManager for git support"
jj new
```

---

## Task 4: Update VCSDetectorTests

Update test expectations for git detection.

**Files:**
- Modify: `TempestTests/VCS/VCSDetectorTests.swift` (lines 1-44)

- [ ] **Step 1: Update VCSDetectorTests for git detection**

Replace the entire `TempestTests/VCS/VCSDetectorTests.swift` with:

```swift
import XCTest
@testable import Tempest

final class VCSDetectorTests: XCTestCase {

    let testDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vcs-test-\(UUID().uuidString)")

    override func setUp() {
        try? FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: testDir)
    }

    func testDetectsJJ() throws {
        try FileManager.default.createDirectory(
            at: testDir.appendingPathComponent(".jj"),
            withIntermediateDirectories: true
        )
        let provider = try VCSDetector.detect(for: testDir)
        XCTAssertTrue(provider is JJProvider)
    }

    func testDetectsGit() throws {
        try FileManager.default.createDirectory(
            at: testDir.appendingPathComponent(".git"),
            withIntermediateDirectories: true
        )
        let provider = try VCSDetector.detect(for: testDir)
        XCTAssertTrue(provider is GitProvider)
    }

    func testDetectsNothing() {
        XCTAssertThrowsError(try VCSDetector.detect(for: testDir)) { error in
            XCTAssertTrue(error is TempestError)
        }
    }

    func testJJPreferredOverGit() throws {
        try FileManager.default.createDirectory(
            at: testDir.appendingPathComponent(".jj"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: testDir.appendingPathComponent(".git"),
            withIntermediateDirectories: true
        )
        let provider = try VCSDetector.detect(for: testDir)
        XCTAssertTrue(provider is JJProvider)
    }
}
```

- [ ] **Step 2: Run existing tests to verify**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests 2>&1 | tail -40`
Expected: All tests pass (JJProviderTests may skip if jj not installed — that's fine)

- [ ] **Step 3: Commit**

```bash
jj describe -m "test: update VCSDetectorTests for git detection"
jj new
```

---

## Task 5: Write GitProvider tests

Full test suite for the new provider.

**Files:**
- Create: `TempestTests/VCS/GitProviderTests.swift`

- [ ] **Step 1: Create GitProviderTests.swift**

Create `TempestTests/VCS/GitProviderTests.swift` with:

```swift
import XCTest
@testable import Tempest

final class GitProviderTests: XCTestCase {

    var testRepoDir: URL!
    var testWorkspaceRoot: URL!

    override func setUp() async throws {
        testRepoDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("git-test-repo-\(UUID().uuidString)")
        testWorkspaceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("git-test-ws-\(UUID().uuidString)")

        try FileManager.default.createDirectory(at: testRepoDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: testWorkspaceRoot, withIntermediateDirectories: true)

        // Use PathResolver to find git
        let resolver = PathResolver()
        let gitPath: String
        do {
            gitPath = try resolver.resolve(binary: "git", configuredPath: nil)
        } catch {
            throw XCTSkip("git not available: \(error)")
        }

        // git init
        try runProcess(gitPath, args: ["init"], in: testRepoDir)
        // Configure user for commits
        try runProcess(gitPath, args: ["config", "user.email", "test@test.com"], in: testRepoDir)
        try runProcess(gitPath, args: ["config", "user.name", "Test"], in: testRepoDir)
        // Create initial commit (git worktrees require at least one commit)
        let readmePath = testRepoDir.appendingPathComponent("README.md")
        try "# Test".write(to: readmePath, atomically: true, encoding: .utf8)
        try runProcess(gitPath, args: ["add", "."], in: testRepoDir)
        try runProcess(gitPath, args: ["commit", "-m", "Initial commit"], in: testRepoDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: testRepoDir)
        try? FileManager.default.removeItem(at: testWorkspaceRoot)
    }

    func testCreateWorkspace() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("test-feature")

        let workspace = try await provider.createWorkspace(name: "test-feature", at: wsPath, branch: "test-feature")

        XCTAssertEqual(workspace.name, "test-feature")
        XCTAssertTrue(FileManager.default.fileExists(atPath: wsPath.path))
    }

    func testCreateWorkspaceBranchDefaultsToName() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("my-branch")

        _ = try await provider.createWorkspace(name: "my-branch", at: wsPath, branch: nil)

        // Verify the worktree was created with branch "my-branch"
        XCTAssertTrue(FileManager.default.fileExists(atPath: wsPath.path))
    }

    func testListWorkspaceNames() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("list-test")

        _ = try await provider.createWorkspace(name: "list-test", at: wsPath, branch: "list-test")
        let names = try await provider.listWorkspaceNames()

        XCTAssertTrue(names.count >= 2)
        XCTAssertTrue(names.contains("default"))
        XCTAssertTrue(names.contains("list-test"))
    }

    func testListWorkspaceNamesMainIsDefault() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let names = try await provider.listWorkspaceNames()

        XCTAssertEqual(names.first, "default")
    }

    func testArchiveWorkspace() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let wsPath = testWorkspaceRoot.appendingPathComponent("to-archive")

        let workspace = try await provider.createWorkspace(name: "to-archive", at: wsPath, branch: "to-archive")
        try await provider.archiveWorkspace(workspace)

        XCTAssertFalse(FileManager.default.fileExists(atPath: wsPath.path))
    }

    func testArchiveMainWorktreeThrows() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let mainWorkspace = TempestWorkspace(
            name: "default",
            path: testRepoDir,
            sourceRepo: testRepoDir
        )

        do {
            try await provider.archiveWorkspace(mainWorkspace)
            XCTFail("Expected cannotArchiveMainWorktree error")
        } catch let error as TempestError {
            if case .cannotArchiveMainWorktree = error {
                // Expected
            } else {
                XCTFail("Wrong error: \(error)")
            }
        }
    }

    func testDiff() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let diff = try await provider.diff(for: TempestWorkspace(
            name: "default",
            path: testRepoDir,
            sourceRepo: testRepoDir
        ))
        XCTAssertNotNil(diff)
    }

    func testStatus() async throws {
        let provider = GitProvider(repoPath: testRepoDir)
        let status = try await provider.status(for: TempestWorkspace(
            name: "default",
            path: testRepoDir,
            sourceRepo: testRepoDir
        ))
        XCTAssertFalse(status.isEmpty)
    }

    func testParseWorktreeListSingleWorktree() {
        let provider = GitProvider(repoPath: testRepoDir)
        let output = """
        worktree /path/to/repo
        HEAD abc123
        branch refs/heads/main

        """
        let names = provider.parseWorktreeList(output)
        XCTAssertEqual(names, ["default"])
    }

    func testParseWorktreeListMultipleWorktrees() {
        let provider = GitProvider(repoPath: testRepoDir)
        let output = """
        worktree /path/to/repo
        HEAD abc123
        branch refs/heads/main

        worktree /path/to/feature-x
        HEAD def456
        branch refs/heads/feature-x

        """
        let names = provider.parseWorktreeList(output)
        XCTAssertEqual(names, ["default", "feature-x"])
    }

    func testParseWorktreeListDetachedHead() {
        let provider = GitProvider(repoPath: testRepoDir)
        let output = """
        worktree /path/to/repo
        HEAD abc123
        branch refs/heads/main

        worktree /path/to/detached-wt
        HEAD def456
        detached

        """
        let names = provider.parseWorktreeList(output)
        XCTAssertEqual(names, ["default", "detached-wt"])
    }

    // MARK: - Helpers

    private func runProcess(_ executable: String, args: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.currentDirectoryPath = directory.path
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let stderr = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(domain: "GitProviderTests", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: stderr])
        }
    }
}
```

- [ ] **Step 2: Run the git provider tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/GitProviderTests 2>&1 | tail -40`
Expected: All tests pass

- [ ] **Step 3: Run full test suite**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests 2>&1 | tail -40`
Expected: All tests pass

- [ ] **Step 4: Commit**

```bash
jj describe -m "test: add GitProvider test suite"
jj new
```

---

## Task 6: Update OnboardingSheet

Change onboarding to require git instead of jj.

**Files:**
- Modify: `Tempest/Views/OnboardingSheet.swift` (lines 1-107)

- [ ] **Step 1: Update OnboardingSheet**

Replace the entire `Tempest/Views/OnboardingSheet.swift` with:

```swift
import SwiftUI

struct OnboardingSheet: View {
    @Bindable var manager: WorkspaceManager
    let onComplete: () -> Void

    @State private var workspaceRoot: String
    @State private var gitFound = false
    @State private var jjFound = false
    @State private var claudeFound = false
    @State private var checking = true

    init(manager: WorkspaceManager, onComplete: @escaping () -> Void) {
        self.manager = manager
        self.onComplete = onComplete
        _workspaceRoot = State(initialValue: manager.config.workspaceRoot)
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "bolt.horizontal.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.indigo)

            Text("Welcome to Tempest")
                .font(.title.bold())

            Text("Parallel Claude Code sessions, each in their own workspace.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Workspace Root")
                    .font(.caption.weight(.semibold))
                HStack {
                    TextField("Path", text: $workspaceRoot)
                        .textFieldStyle(.roundedBorder)
                    Button("Browse...") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let url = panel.url {
                            workspaceRoot = url.path
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                BinaryCheckRow(name: "git", found: gitFound, checking: checking)
                BinaryCheckRow(name: "jj", found: jjFound, checking: checking, optional: true)
                BinaryCheckRow(name: "claude", found: claudeFound, checking: checking)
            }

            Divider()

            Button("Get Started") {
                manager.config.workspaceRoot = workspaceRoot
                try? manager.config.save(to: AppConfig.configFileURL)
                onComplete()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(checking || !gitFound || !claudeFound)
        }
        .padding(32)
        .frame(width: 450)
        .task {
            await checkBinaries()
        }
    }

    private func checkBinaries() async {
        let resolver = PathResolver()
        gitFound = (try? resolver.resolve(binary: "git", configuredPath: manager.config.gitPath)) != nil
        jjFound = (try? resolver.resolve(binary: "jj", configuredPath: manager.config.jjPath)) != nil
        claudeFound = (try? resolver.resolve(binary: "claude", configuredPath: manager.config.claudePath)) != nil
        checking = false
    }
}

struct BinaryCheckRow: View {
    let name: String
    let found: Bool
    let checking: Bool
    var optional: Bool = false

    var body: some View {
        HStack {
            if checking {
                ProgressView()
                    .controlSize(.small)
            } else if found {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else if optional {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.yellow)
            } else {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
            }
            Text(name)
                .font(.body.monospaced())
            Spacer()
            if !checking && !found {
                if optional {
                    Text("Not installed — \(name) repositories won't be available")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                } else {
                    Text("Not found")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }
        }
    }
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
jj describe -m "feat: update onboarding to require git instead of jj"
jj new
```

---

## Task 7: Update NewWorkspaceSheet with branch field

Add the branch name field for git repos.

**Files:**
- Modify: `Tempest/Views/NewWorkspaceSheet.swift` (lines 1-70)

- [ ] **Step 1: Update NewWorkspaceSheet**

Replace the entire `Tempest/Views/NewWorkspaceSheet.swift` with:

```swift
import SwiftUI

struct NewWorkspaceSheet: View {
    let repo: SourceRepo
    var manager: WorkspaceManager
    let onDismiss: () -> Void

    @State private var workspaceName = ""
    @State private var branchName = ""
    @State private var branchManuallyEdited = false
    @State private var isUpdatingBranchFromWorkspace = false
    @State private var isCreating = false
    @State private var errorMessage: String?

    private var isGitRepo: Bool {
        manager.vcsType(for: repo) == .git
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("New Workspace")
                .font(.headline)

            Text("Create a new workspace in \(repo.name)")
                .foregroundStyle(.secondary)

            TextField("Workspace name", text: $workspaceName)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("workspace-name-field")
                .onSubmit { createWorkspace() }
                .onChange(of: workspaceName) { _, newValue in
                    if !branchManuallyEdited {
                        isUpdatingBranchFromWorkspace = true
                        branchName = newValue
                        isUpdatingBranchFromWorkspace = false
                    }
                }

            if isGitRepo {
                TextField("Branch name", text: $branchName)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("branch-name-field")
                    .onChange(of: branchName) { _, _ in
                        // Only mark as manually edited if this change
                        // was NOT triggered by workspace name auto-sync
                        if !isUpdatingBranchFromWorkspace {
                            branchManuallyEdited = true
                        }
                    }
            }

            if let error = errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.caption)
            }

            HStack {
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("Create") { createWorkspace() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValidName || (isGitRepo && !isValidBranch) || isCreating)
                    .accessibilityIdentifier("create-workspace-button")
            }
        }
        .padding(24)
        .frame(width: 350)
    }

    private var isValidName: Bool {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|. ")
        return !workspaceName.isEmpty
            && workspaceName.rangeOfCharacter(from: invalid) == nil
            && !manager.workspaces(for: repo).contains { $0.name == workspaceName }
    }

    private var isValidBranch: Bool {
        guard !branchName.isEmpty else { return false }
        if branchName.contains("..") { return false }
        if branchName.hasPrefix(".") { return false }
        let invalidBranch = CharacterSet(charactersIn: ":\\~ ")
            .union(.controlCharacters)
        return branchName.rangeOfCharacter(from: invalidBranch) == nil
    }

    private func createWorkspace() {
        guard isValidName else {
            errorMessage = workspaceName.isEmpty ? nil : "Invalid name or name already in use."
            return
        }
        if isGitRepo && !isValidBranch {
            errorMessage = "Invalid branch name."
            return
        }
        isCreating = true
        errorMessage = nil

        Task {
            do {
                try await manager.createWorkspace(
                    name: workspaceName,
                    for: repo,
                    branch: isGitRepo ? branchName : nil
                )
                onDismiss()
            } catch {
                errorMessage = error.localizedDescription
                isCreating = false
            }
        }
    }
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 3: Run full test suite**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests 2>&1 | tail -40`
Expected: All tests pass

- [ ] **Step 4: Commit**

```bash
jj describe -m "feat: add branch picker to workspace creation for git repos"
jj new
```

---

## Task 8: Final verification

Run the complete build and test suite.

- [ ] **Step 1: Full build**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -20`
Expected: BUILD SUCCEEDED

- [ ] **Step 2: Full test suite**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests 2>&1 | tail -40`
Expected: All tests pass

- [ ] **Step 3: Final commit**

```bash
jj describe -m "feat: complete git support — Tempest now works with git-only repos"
```
