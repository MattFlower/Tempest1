# Browser Bookmarks Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a per-repository bookmark system to Tempest's browser tabs, with a star button to toggle bookmarks and a dropdown to browse/manage them.

**Architecture:** Standalone `BookmarkManager` class with its own JSON persistence, scoped per-repo via SHA256-hashed path. Injected into SwiftUI views via `@Environment`. UI integrated into `BrowserTabView` toolbar.

**Tech Stack:** Swift 6.0, SwiftUI, `@Observable`, CryptoKit (SHA256), JSONEncoder/Decoder

**Spec:** `docs/superpowers/specs/2026-03-25-browser-bookmarks-design.md`

---

## File Structure

| Action | Path | Responsibility |
|--------|------|----------------|
| Create | `Tempest/Browser/BookmarkManager.swift` | `Bookmark` model, `RepoBookmarks` wrapper, `BookmarkManager` class (CRUD + persistence), URL normalization, environment key |
| Create | `TempestTests/Browser/BookmarkManagerTests.swift` | Unit tests for BookmarkManager |
| Modify | `Tempest/Browser/BrowserTabView.swift` | Star button, bookmark dropdown, inline edit/delete |
| Modify | `Tempest/Workspace/WorkspaceManager.swift` | `bookmarkManagers` dictionary, `bookmarkManager(for:)` accessor |
| Modify | `Tempest/Views/WorkspaceDetailView.swift` | Inject `BookmarkManager` into environment |

---

### Task 1: BookmarkManager — Model, Persistence, and Tests

**Files:**
- Create: `Tempest/Browser/BookmarkManager.swift`
- Create: `TempestTests/Browser/BookmarkManagerTests.swift`

- [ ] **Step 1: Write the Bookmark model and RepoBookmarks wrapper**

Create `Tempest/Browser/BookmarkManager.swift` with the data model and URL normalization helper:

```swift
import Foundation
import CryptoKit
import SwiftUI

// MARK: - Model

struct Bookmark: Codable, Identifiable, Equatable {
    let id: UUID
    var url: String
    var label: String
    let createdAt: Date
    var position: Int
}

struct RepoBookmarks: Codable {
    var version: Int = 1
    var bookmarks: [Bookmark] = []
}
```

- [ ] **Step 2: Write the URL normalization function**

Add to the same file, below the model:

```swift
// MARK: - URL Normalization

/// Normalizes a URL for bookmark comparison:
/// - Lowercase scheme and host
/// - Strip trailing slash from path
/// - Preserve path, query, and fragment as-is
func normalizeBookmarkURL(_ urlString: String) -> String {
    guard let components = URLComponents(string: urlString) else {
        return urlString
    }
    var normalized = URLComponents()
    normalized.scheme = components.scheme?.lowercased()
    normalized.host = components.host?.lowercased()
    normalized.port = components.port
    normalized.user = components.user
    normalized.password = components.password
    var path = components.path
    if path.hasSuffix("/") && path != "/" {
        path = String(path.dropLast())
    }
    normalized.path = path
    normalized.query = components.query
    normalized.fragment = components.fragment
    return normalized.string ?? urlString
}
```

- [ ] **Step 3: Write failing tests for URL normalization**

Create `TempestTests/Browser/BookmarkManagerTests.swift`:

```swift
import XCTest
@testable import Tempest

@MainActor
final class BookmarkManagerTests: XCTestCase {

    // MARK: - URL Normalization

    func testNormalizeURLLowercasesSchemeAndHost() {
        XCTAssertEqual(
            normalizeBookmarkURL("HTTPS://GitHub.COM/org/repo"),
            "https://github.com/org/repo"
        )
    }

    func testNormalizeURLStripsTrailingSlash() {
        XCTAssertEqual(
            normalizeBookmarkURL("https://example.com/path/"),
            "https://example.com/path"
        )
    }

    func testNormalizeURLPreservesQueryAndFragment() {
        XCTAssertEqual(
            normalizeBookmarkURL("https://example.com/search?q=test#section"),
            "https://example.com/search?q=test#section"
        )
    }

    func testNormalizeURLRootPathKeptAsIs() {
        XCTAssertEqual(
            normalizeBookmarkURL("https://example.com/"),
            "https://example.com/"
        )
    }

    func testNormalizeURLInvalidStringReturnsOriginal() {
        let invalid = "not a url at all %%"
        XCTAssertEqual(normalizeBookmarkURL(invalid), invalid)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/BookmarkManagerTests`

Expected: All 5 URL normalization tests PASS.

- [ ] **Step 5: Write the BookmarkManager class**

Add to `Tempest/Browser/BookmarkManager.swift`, below the normalization function:

```swift
// MARK: - BookmarkManager

@MainActor @Observable
class BookmarkManager {
    private(set) var bookmarks: [Bookmark] = []
    private let filePath: URL
    private let repoPath: URL

    init(repoPath: URL) {
        self.repoPath = repoPath
        let canonical = repoPath.standardizedFileURL.path
        let hash = SHA256.hash(data: Data(canonical.utf8))
        let hashString = hash.compactMap { String(format: "%02x", $0) }.joined()

        let bookmarksDir = AppConfig.configDirURL.appendingPathComponent("bookmarks")
        self.filePath = bookmarksDir.appendingPathComponent("\(hashString).json")

        load()
        updateIndex(hash: hashString, repoPath: canonical)
    }

    // MARK: - CRUD

    func add(url: String, label: String) {
        let normalized = normalizeBookmarkURL(url)
        guard !contains(url: normalized) else { return }
        let position = (bookmarks.map(\.position).max() ?? -1) + 1
        let bookmark = Bookmark(
            id: UUID(),
            url: normalized,
            label: label,
            createdAt: Date(),
            position: position
        )
        bookmarks.append(bookmark)
        save()
    }

    func remove(id: UUID) {
        bookmarks.removeAll { $0.id == id }
        save()
    }

    func update(id: UUID, label: String) {
        guard let index = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        bookmarks[index].label = label
        save()
    }

    func move(fromIndex: Int, toIndex: Int) {
        guard fromIndex != toIndex,
              bookmarks.indices.contains(fromIndex),
              bookmarks.indices.contains(toIndex) else { return }
        let item = bookmarks.remove(at: fromIndex)
        bookmarks.insert(item, at: toIndex)
        for i in bookmarks.indices {
            bookmarks[i].position = i
        }
        save()
    }

    func contains(url: String) -> Bool {
        bookmark(for: url) != nil
    }

    func bookmark(for url: String) -> Bookmark? {
        let normalized = normalizeBookmarkURL(url)
        return bookmarks.first { normalizeBookmarkURL($0.url) == normalized }
    }

    // MARK: - Persistence

    private func load() {
        guard FileManager.default.fileExists(atPath: filePath.path) else { return }
        do {
            let data = try Data(contentsOf: filePath)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(RepoBookmarks.self, from: data)
            bookmarks = decoded.bookmarks.sorted { $0.position < $1.position }
        } catch {
            // Corrupt file — start fresh
            bookmarks = []
        }
    }

    private func save() {
        do {
            let dir = filePath.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let wrapper = RepoBookmarks(bookmarks: bookmarks)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(wrapper)
            try data.write(to: filePath, options: .atomic)
        } catch {
            // Silently fail — bookmarks are not critical
        }
    }

    private func updateIndex(hash: String, repoPath: String) {
        let indexURL = filePath.deletingLastPathComponent().appendingPathComponent("index.json")
        var index: [String: String] = [:]
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            index = decoded
        }
        index[hash] = repoPath
        if let data = try? JSONEncoder().encode(index) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}
```

- [ ] **Step 6: Add the Environment key for BookmarkManager**

Add to the bottom of `Tempest/Browser/BookmarkManager.swift`:

```swift
// MARK: - Environment Key

private struct BookmarkManagerKey: EnvironmentKey {
    static let defaultValue: BookmarkManager? = nil
}

extension EnvironmentValues {
    var bookmarkManager: BookmarkManager? {
        get { self[BookmarkManagerKey.self] }
        set { self[BookmarkManagerKey.self] = newValue }
    }
}
```

- [ ] **Step 7: Write failing tests for BookmarkManager CRUD**

Add to `TempestTests/Browser/BookmarkManagerTests.swift`:

```swift
    // MARK: - Helper

    /// Creates a BookmarkManager backed by a temporary directory so tests
    /// don't pollute the real config.
    private func makeTempManager() -> BookmarkManager {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        // Point AppConfig.configDirURL to temp dir for this test
        AppConfig.configDirURL = tempDir
        let repoPath = URL(fileURLWithPath: "/tmp/test-repo-\(UUID().uuidString)")
        return BookmarkManager(repoPath: repoPath)
    }

    // MARK: - CRUD

    func testAddBookmark() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Example")
        XCTAssertEqual(manager.bookmarks.count, 1)
        XCTAssertEqual(manager.bookmarks[0].label, "Example")
        XCTAssertEqual(manager.bookmarks[0].url, "https://example.com")
    }

    func testAddDuplicateURLIsIgnored() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "First")
        manager.add(url: "https://example.com", label: "Second")
        XCTAssertEqual(manager.bookmarks.count, 1)
        XCTAssertEqual(manager.bookmarks[0].label, "First")
    }

    func testAddNormalizesURL() {
        let manager = makeTempManager()
        manager.add(url: "HTTPS://Example.COM/path/", label: "Test")
        XCTAssertEqual(manager.bookmarks[0].url, "https://example.com/path")
    }

    func testRemoveBookmark() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Example")
        let id = manager.bookmarks[0].id
        manager.remove(id: id)
        XCTAssertTrue(manager.bookmarks.isEmpty)
    }

    func testUpdateLabel() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Old")
        let id = manager.bookmarks[0].id
        manager.update(id: id, label: "New")
        XCTAssertEqual(manager.bookmarks[0].label, "New")
    }

    func testContainsURL() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Example")
        XCTAssertTrue(manager.contains(url: "https://example.com"))
        XCTAssertTrue(manager.contains(url: "HTTPS://EXAMPLE.COM"))
        XCTAssertFalse(manager.contains(url: "https://other.com"))
    }

    func testBookmarkForURL() {
        let manager = makeTempManager()
        manager.add(url: "https://example.com", label: "Example")
        XCTAssertNotNil(manager.bookmark(for: "https://example.com"))
        XCTAssertNil(manager.bookmark(for: "https://other.com"))
    }

    func testMoveBookmark() {
        let manager = makeTempManager()
        manager.add(url: "https://a.com", label: "A")
        manager.add(url: "https://b.com", label: "B")
        manager.add(url: "https://c.com", label: "C")
        manager.move(fromIndex: 2, toIndex: 0)
        XCTAssertEqual(manager.bookmarks.map(\.label), ["C", "A", "B"])
        XCTAssertEqual(manager.bookmarks.map(\.position), [0, 1, 2])
    }

    func testPositionAutoIncrements() {
        let manager = makeTempManager()
        manager.add(url: "https://a.com", label: "A")
        manager.add(url: "https://b.com", label: "B")
        XCTAssertEqual(manager.bookmarks[0].position, 0)
        XCTAssertEqual(manager.bookmarks[1].position, 1)
    }
```

- [ ] **Step 8: Write failing tests for persistence**

Add to `TempestTests/Browser/BookmarkManagerTests.swift`:

```swift
    // MARK: - Persistence

    func testPersistenceRoundTrip() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        AppConfig.configDirURL = tempDir
        let repoPath = URL(fileURLWithPath: "/tmp/test-repo-persistence")

        let manager1 = BookmarkManager(repoPath: repoPath)
        manager1.add(url: "https://example.com", label: "Saved")

        // Create a second manager for same repo — should load from disk
        let manager2 = BookmarkManager(repoPath: repoPath)
        XCTAssertEqual(manager2.bookmarks.count, 1)
        XCTAssertEqual(manager2.bookmarks[0].label, "Saved")
        XCTAssertEqual(manager2.bookmarks[0].url, "https://example.com")
    }

    func testCorruptFileStartsEmpty() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        AppConfig.configDirURL = tempDir

        // Write garbage to the bookmarks file
        let repoPath = URL(fileURLWithPath: "/tmp/test-repo-corrupt")
        let canonical = repoPath.standardizedFileURL.path
        let hash = SHA256.hash(data: Data(canonical.utf8))
        let hashString = hash.compactMap { String(format: "%02x", $0) }.joined()
        let bookmarksDir = tempDir.appendingPathComponent("bookmarks")
        try? FileManager.default.createDirectory(at: bookmarksDir, withIntermediateDirectories: true)
        let filePath = bookmarksDir.appendingPathComponent("\(hashString).json")
        try? "not json".data(using: .utf8)!.write(to: filePath)

        let manager = BookmarkManager(repoPath: repoPath)
        XCTAssertTrue(manager.bookmarks.isEmpty)
    }

    func testMissingFileStartsEmpty() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        AppConfig.configDirURL = tempDir
        let repoPath = URL(fileURLWithPath: "/tmp/test-repo-missing-\(UUID().uuidString)")
        let manager = BookmarkManager(repoPath: repoPath)
        XCTAssertTrue(manager.bookmarks.isEmpty)
    }
```

- [ ] **Step 9: Run all BookmarkManager tests**

Run: `xcodegen generate && xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests/BookmarkManagerTests`

Expected: All tests PASS (5 normalization + 9 CRUD + 3 persistence = 17 tests).

- [ ] **Step 10: Commit**

```bash
jj describe -m "Add BookmarkManager with model, persistence, and tests"
jj new
```

---

### Task 2: WorkspaceManager Integration

**Files:**
- Modify: `Tempest/Workspace/WorkspaceManager.swift`

- [ ] **Step 1: Add bookmarkManagers dictionary and accessor**

In `Tempest/Workspace/WorkspaceManager.swift`, add after the `savedSessionState` property (line 19):

```swift
    /// Per-repo bookmark managers, keyed by source repo URL.
    /// Multiple workspaces from the same repo share one manager.
    private var bookmarkManagers: [URL: BookmarkManager] = [:]

    func bookmarkManager(for workspace: TempestWorkspace) -> BookmarkManager {
        let repoURL = workspace.sourceRepo.standardizedFileURL
        if let existing = bookmarkManagers[repoURL] {
            return existing
        }
        let manager = BookmarkManager(repoPath: repoURL)
        bookmarkManagers[repoURL] = manager
        return manager
    }
```

- [ ] **Step 2: Run existing tests to verify no regressions**

Run: `xcodegen generate && xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests`

Expected: All existing tests PASS.

- [ ] **Step 3: Commit**

```bash
jj describe -m "Add bookmark manager registry to WorkspaceManager"
jj new
```

---

### Task 3: Environment Injection in WorkspaceDetailView

**Files:**
- Modify: `Tempest/Views/WorkspaceDetailView.swift`

- [ ] **Step 1: Inject BookmarkManager into the environment**

In `WorkspaceDetailView.swift`, the view's `body` contains a `VStack` with the workspace content, followed by modifier chains (`.onAppear`, `.onDisappear`, `.modifier(WorkspaceNotificationHandlers(...))`).

First, add a computed property to get the bookmark manager. Add after the `isSelected` computed property (around line 25):

```swift
    private var bookmarkManager: BookmarkManager {
        manager.bookmarkManager(for: workspace)
    }
```

Then add the environment modifier to the `VStack` in `body`. Add it after the `.onDisappear` modifier (around line 95), before the `.modifier(WorkspaceNotificationHandlers(...))`:

```swift
    .environment(\.bookmarkManager, bookmarkManager)
```

- [ ] **Step 2: Build to verify compilation**

Run: `xcodegen generate && xcodebuild build -scheme Tempest -destination 'platform=macOS'`

Expected: Build succeeds.

- [ ] **Step 3: Commit**

```bash
jj describe -m "Inject BookmarkManager into browser view environment"
jj new
```

---

### Task 4: Star Button UI in BrowserTabView

**Files:**
- Modify: `Tempest/Browser/BrowserTabView.swift`

- [ ] **Step 1: Add environment and state properties**

At the top of `BrowserTabView`, add after the existing `@State private var urlFieldText` (line 6):

```swift
    @Environment(\.bookmarkManager) private var bookmarkManager
    @State private var showBookmarkEditPopover = false
```

- [ ] **Step 2: Add computed property for bookmark state**

Add below the properties:

```swift
    private var isCurrentPageBookmarked: Bool {
        guard !state.currentURL.isEmpty else { return false }
        return bookmarkManager?.contains(url: state.currentURL) ?? false
    }
```

- [ ] **Step 3: Add star button to the toolbar**

In the `browserToolbar` computed property, add the star button after the `TextField` (after the `.onSubmit` closure, around line 54). Insert before the closing `}` of the HStack:

```swift
            // Bookmark star
            if let bookmarkManager {
                Button(action: { toggleBookmark() }) {
                    Image(systemName: isCurrentPageBookmarked ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isCurrentPageBookmarked ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
                .disabled(state.currentURL.isEmpty)
                .popover(isPresented: $showBookmarkEditPopover) {
                    BookmarkEditPopover(
                        bookmarkManager: bookmarkManager,
                        url: state.currentURL
                    )
                }
            }
```

- [ ] **Step 4: Add the toggleBookmark method**

Add below the existing `navigateToURL()` method:

```swift
    private func toggleBookmark() {
        guard let bookmarkManager, !state.currentURL.isEmpty else { return }
        if isCurrentPageBookmarked {
            showBookmarkEditPopover = true
        } else {
            let label = state.title.isEmpty || state.title == "New Tab"
                ? state.currentURL
                : state.title
            bookmarkManager.add(url: state.currentURL, label: label)
        }
    }
```

- [ ] **Step 5: Create the BookmarkEditPopover view**

Add at the bottom of `BrowserTabView.swift` (outside the `BrowserTabView` struct):

```swift
private struct BookmarkEditPopover: View {
    let bookmarkManager: BookmarkManager
    let url: String
    @State private var labelText: String = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Edit Bookmark")
                .font(.system(size: 12, weight: .semibold))

            TextField("Label", text: $labelText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.06))
                .cornerRadius(6)
                .onSubmit {
                    saveLabel()
                    dismiss()
                }

            HStack {
                Button("Remove") {
                    if let bookmark = bookmarkManager.bookmark(for: url) {
                        bookmarkManager.remove(id: bookmark.id)
                    }
                    dismiss()
                }
                .foregroundStyle(.red)

                Spacer()

                Button("Done") {
                    saveLabel()
                    dismiss()
                }
            }
            .font(.system(size: 11))
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 220)
        .onAppear {
            if let bookmark = bookmarkManager.bookmark(for: url) {
                labelText = bookmark.label
            }
        }
    }

    private func saveLabel() {
        if let bookmark = bookmarkManager.bookmark(for: url), !labelText.isEmpty {
            bookmarkManager.update(id: bookmark.id, label: labelText)
        }
    }
}
```

- [ ] **Step 6: Build to verify compilation**

Run: `xcodegen generate && xcodebuild build -scheme Tempest -destination 'platform=macOS'`

Expected: Build succeeds.

- [ ] **Step 7: Commit**

```bash
jj describe -m "Add bookmark star button to browser toolbar"
jj new
```

---

### Task 5: Bookmark Dropdown UI

**Files:**
- Modify: `Tempest/Browser/BrowserTabView.swift`

- [ ] **Step 1: Add dropdown state**

Add to the `BrowserTabView` properties, after `showBookmarkEditPopover`:

```swift
    @State private var showBookmarkList = false
```

- [ ] **Step 2: Add the book button to the toolbar**

In `browserToolbar`, add after the star button (before the HStack closing brace):

```swift
            // Bookmark list
            if let bookmarkManager {
                Button(action: { showBookmarkList.toggle() }) {
                    Image(systemName: "book")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showBookmarkList) {
                    BookmarkListPopover(
                        bookmarkManager: bookmarkManager,
                        onSelect: { url in
                            showBookmarkList = false
                            state.loadURL(url)
                        }
                    )
                }
            }
```

- [ ] **Step 3: Create the BookmarkListPopover view**

Add at the bottom of `BrowserTabView.swift`:

```swift
private struct BookmarkListPopover: View {
    let bookmarkManager: BookmarkManager
    let onSelect: (String) -> Void
    @State private var editingID: UUID?
    @State private var editText: String = ""
    @State private var hoveredID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Bookmarks")
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            Divider()

            if bookmarkManager.bookmarks.isEmpty {
                VStack(spacing: 4) {
                    Text("No bookmarks yet")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("Click the ★ icon to bookmark a page")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(bookmarkManager.bookmarks) { bookmark in
                            bookmarkRow(bookmark)
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
        }
        .frame(width: 280)
    }

    @ViewBuilder
    private func bookmarkRow(_ bookmark: Bookmark) -> some View {
        HStack(spacing: 8) {
            if editingID == bookmark.id {
                TextField("Label", text: $editText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(4)
                    .onSubmit {
                        bookmarkManager.update(id: bookmark.id, label: editText)
                        editingID = nil
                    }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(bookmark.label)
                        .font(.system(size: 12))
                        .lineLimit(1)
                    Text(bookmark.url)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if hoveredID == bookmark.id {
                    Button(action: {
                        bookmarkManager.remove(id: bookmark.id)
                    }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onHover { isHovered in
            hoveredID = isHovered ? bookmark.id : nil
        }
        .onTapGesture {
            if editingID == nil {
                onSelect(bookmark.url)
            }
        }
        .contextMenu {
            Button("Edit Label...") {
                editText = bookmark.label
                editingID = bookmark.id
            }
            Button("Delete", role: .destructive) {
                bookmarkManager.remove(id: bookmark.id)
            }
        }
    }
}
```

- [ ] **Step 4: Build to verify compilation**

Run: `xcodegen generate && xcodebuild build -scheme Tempest -destination 'platform=macOS'`

Expected: Build succeeds.

- [ ] **Step 5: Run all tests to verify no regressions**

Run: `xcodegen generate && xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests`

Expected: All tests PASS.

- [ ] **Step 6: Commit**

```bash
jj describe -m "Add bookmark list dropdown to browser toolbar"
jj new
```

---

### Task 6: Manual Verification

- [ ] **Step 1: Build and run the app**

Run: `xcodegen generate && xcodebuild build -scheme Tempest -configuration Debug -destination 'platform=macOS' -derivedDataPath build && build/Build/Products/Debug/Tempest.app/Contents/MacOS/Tempest`

- [ ] **Step 2: Verify the following manually**

1. Open a workspace, create a browser tab
2. Navigate to a URL — star should appear unfilled
3. Click the star — it should fill yellow, bookmark is added
4. Click the filled star — edit popover appears with label field and Remove button
5. Edit the label, click Done — label updates
6. Click the book icon — dropdown shows the bookmark
7. Click the bookmark in the dropdown — current tab navigates to that URL
8. Hover over a bookmark row — X button appears; click it to delete
9. Right-click a bookmark — context menu shows Edit Label... and Delete
10. Close and reopen the app — bookmarks persist
11. Open a second workspace from the same repo — same bookmarks appear

- [ ] **Step 3: Final commit if any fixes needed**

```bash
jj describe -m "Browser bookmarks: final polish"
jj new
```
