# Browser Bookmarks Design

## Overview

Add a per-repository bookmark system to Tempest's browser tabs. Bookmarks are stored locally in Tempest's config directory, scoped by repository — all workspaces created from the same repo share the same bookmark list.

## Data Model

```swift
struct Bookmark: Codable, Identifiable {
    let id: UUID
    var url: String
    var label: String
    let createdAt: Date
    var position: Int
}

struct RepoBookmarks: Codable {
    var version: Int = 1
    var bookmarks: [Bookmark]
}
```

- `label` defaults to the page title from WKWebView, editable by the user.
- `position` is an integer for ordering.
- Storage path: `~/.config/tempest/bookmarks/<sha256-of-repo-path>.json`
- SHA256 hash is computed from the canonical repo path (`URL.standardizedFileURL.path`).
- An index file `~/.config/tempest/bookmarks/index.json` maps `{ hash: repoPath }` for discoverability.

## BookmarkManager

```swift
@Observable
class BookmarkManager {
    private(set) var bookmarks: [Bookmark] = []
    private let filePath: URL

    init(repoPath: URL)

    func add(url: String, label: String)
    func remove(id: UUID)
    func update(id: UUID, label: String)
    func move(fromIndex: Int, toIndex: Int)
    func contains(url: String) -> Bool
    func bookmark(for url: String) -> Bookmark?

    private func load()
    private func save()
}
```

- `@Observable` for SwiftUI reactivity.
- Save-on-mutate — every add/remove/update/move writes to disk immediately.
- One instance per repo; multiple workspaces from the same repo share the same instance.
- URL comparison normalizes: lowercase scheme + host, strip trailing slash, keep path/query/fragment as-is.

## UI

### Star Button (toggle bookmark)

- Location: right side of the URL bar in `BrowserTabView`.
- SF Symbol: `star.fill` when current URL is bookmarked, `star` when not.
- Click unfilled star → adds bookmark with page title as default label.
- Click filled star → shows popover with label text field + "Remove Bookmark" button.
- Star state reacts to `BrowserTabState.currentURL` changes.

### Bookmark Dropdown (list + manage)

- Triggered by a `book` SF Symbol button in the toolbar, next to the star.
- Scrollable list of all bookmarks for the repo.
- Each row: label (primary), URL (secondary, gray).
- Click a row → navigates current tab to that URL.
- Hover reveals inline `xmark` button for delete.
- Right-click shows context menu: "Edit Label...", "Delete".
- "Edit Label..." replaces label text with an inline text field.
- Empty state: "No bookmarks yet" with hint to use the star icon.

## Integration

### WorkspaceManager

- New property: `bookmarkManagers: [URL: BookmarkManager]` keyed by source repo path.
- `bookmarkManager(for workspace: TempestWorkspace) -> BookmarkManager` — looks up or creates the instance.

### Environment Injection

- `WorkspaceDetailView` injects `BookmarkManager` into the environment.
- All `BrowserTabView` instances access it via `@Environment`.

### Files Changed

- **New:** `Tempest/Browser/BookmarkManager.swift` — model + persistence.
- **Modified:** `Tempest/Browser/BrowserTabView.swift` — star button, dropdown UI.
- **Modified:** `Tempest/Workspace/WorkspaceManager.swift` — manager dictionary + accessor.
- **Modified:** `Tempest/Views/WorkspaceDetailView.swift` — environment injection.

## Edge Cases & Constraints

- **URL normalization:** lowercase scheme + host, strip trailing slash, preserve path/query/fragment.
- **Concurrent access:** shared instance per repo, no file contention.
- **Repo identifier:** SHA256 of `URL.standardizedFileURL.path`. Index file maps hash → path.
- **No duplicate URLs:** adding a bookmark for an already-bookmarked URL shows the edit popover instead.
- **No hard bookmark limit:** dropdown is the practical constraint; search/filtering can be added later.
- **Error handling:** missing or corrupt file → start with empty list. Missing directory → create on first save.
