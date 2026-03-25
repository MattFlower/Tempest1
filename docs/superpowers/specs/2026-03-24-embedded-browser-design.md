# Embedded Chromium Browser Tabs

**Date:** 2026-03-24
**Status:** Draft

## Overview

Add embedded Chromium browser tabs to Tempest, allowing users to view documentation, test web apps, and browse the web without leaving the application. Browser tabs live alongside terminal and Claude tabs within the existing pane system, scoped per-workspace.

## Goals

- Open browser tabs via the existing New/Split menus and a keyboard shortcut
- Click a URL in a terminal session to open it in a new browser tab in the same pane
- Chromium rendering engine (not WebKit) — required for web apps that don't support Safari
- Shared browser profile across all tabs/workspaces (cookies, login state)
- Per-workspace tab sets (switching workspaces switches visible browser tabs)
- 1Password access via macOS system autofill (no Chrome extension needed)
- Minimal UI: URL bar + back/forward/reload — no bookmarks bar or browser-style tab strip
- Session persistence: browser tab URLs saved and restored across app restarts

## Non-Goals (Future Enhancements)

- Chrome extension support
- Bookmarks bar or tab bar within pane
- Chrome DevTools panel
- Download manager UI
- Find-in-page
- Preference to route URLs to system browser instead

## Architecture

Three layers:

```
┌─────────────────────────────────────────┐
│  SwiftUI Views (BrowserTabView)         │  URL bar, nav buttons, SwiftUI wrapper
├─────────────────────────────────────────┤
│  CEF Bridge (CEFManager + CEFBrowserView)│  NSViewRepresentable, Obj-C++ bridge
├─────────────────────────────────────────┤
│  CEF Framework (libcef)                 │  Chromium engine, shared profile
└─────────────────────────────────────────┘
```

### CEFManager (Singleton)

Owns the CEF lifecycle:

- Initialized in `AppDelegate.applicationDidFinishLaunching` on the main thread — CEF must start before any browser instances are created
- Configures a shared profile directory at `~/Library/Application Support/Tempest/CEFProfile/` for cookies, local storage, and cache
- Handles CEF shutdown in `applicationWillTerminate`

### CEF Swift Bridge

CEF is a C/C++ library. The bridge uses CEF's C API for simpler Objective-C++ interop:

```
Swift ←→ Objective-C++ wrapper ←→ CEF C API (cef_capi.h)
```

Wrapper classes:

- **`CEFApplication`** — wraps `cef_initialize` / `cef_shutdown` / message loop integration. Since Tempest uses SwiftUI's main thread run loop, CEF's message loop must be pumped externally via `CefDoMessageLoopWork()` on a timer (e.g., `CVDisplayLink` or `Timer`-based pump)
- **`CEFBrowser`** — wraps a single browser instance: `loadURL()`, `goBack()`, `goForward()`, `reload()`
- **`CEFBrowserViewHost`** — `NSView` subclass that hosts the CEF browser's rendered content

### NSViewRepresentable

```swift
struct CEFBrowserView: NSViewRepresentable {
    let browserState: BrowserTabState

    func makeNSView(context: Context) -> CEFBrowserViewHost { ... }
    func updateNSView(_ nsView: CEFBrowserViewHost, context: Context) { ... }
}
```

### 1Password

Works via macOS system autofill in CEF text fields. No special integration from Tempest's side — 1Password 8 registers as a macOS credential provider and works in any app's text fields.

### CEF Helper Subprocess

CEF requires a separate helper app bundle (`Tempest Helper.app`) for renderer, GPU, and utility subprocesses. This helper must be bundled at `Tempest.app/Contents/Frameworks/Tempest Helper.app` and configured in `project.yml` as a separate target with `SKIP_INSTALL: YES` and `ENABLE_HARDENED_RUNTIME: YES` (per CLAUDE.md signing rules for non-app targets).

### Binary Size

~100-150MB for the CEF framework, bundled in `Tempest.app/Contents/Frameworks/`.

### Build Integration

CEF prebuilt framework added to `project.yml` (XcodeGen) as an embedded framework with a copy-frameworks build phase. After changes, run `xcodegen generate` to regenerate the Xcode project.

## Data Model Changes

### PaneTabKind

New case added:

```swift
enum PaneTabKind {
    case claude
    case shell
    case historyViewer
    case browser
}
```

### PaneTab

New optional browser state, parallel to `terminalState`:

```swift
struct PaneTab: Identifiable {
    let id: UUID
    let terminalState: TerminalViewState?
    let browserState: BrowserTabState?  // nil for non-browser tabs
    let kind: PaneTabKind
    let label: String
    var isAlive: Bool
    var processID: pid_t?
}
```

### BrowserTabState

Observable object holding live browser state:

```swift
@Observable
class BrowserTabState {
    let browserInstance: CEFBrowser
    var currentURL: String = ""
    var title: String = "New Tab"
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var isLoading: Bool = false
}
```

### Session Persistence

New case in `PaneTabKindState` and new field in `PaneTabState`:

```swift
enum PaneTabKindState: String, Codable {
    case claude
    case shell
    case historyViewer
    case browser
}

struct PaneTabState: Codable {
    let kind: PaneTabKindState
    let label: String
    let sessionID: String?
    let historyViewerState: HistoryViewerTabState?
    let browserURL: String?  // saves current URL for restore
}
```

On restore, browser tabs re-navigate to their saved URL.

## View Layer

### BrowserTabView

Minimal chrome above the web content:

```
┌──────────────────────────────────────────────────┐
│ ◀ ▶ ↻  │ https://github.com/user/repo/pulls    │
├──────────────────────────────────────────────────┤
│                                                  │
│              (CEF web content)                   │
│                                                  │
└──────────────────────────────────────────────────┘
```

URL bar is a `TextField` with back/forward/reload buttons in an `HStack`, sitting above the `CEFBrowserView`.

### PaneView Changes

Browser tabs follow the **terminal keep-alive pattern** — they stay alive when not selected so page state, scroll position, and form inputs are preserved:

```swift
ForEach(pane.tabs.filter { $0.browserState != nil }) { tab in
    let isSelected = tab.id == pane.selectedTabID
    BrowserTabView(state: tab.browserState!)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(tab.id)
        .opacity(isSelected ? 1 : 0)
        .allowsHitTesting(isSelected)
}
```

Browser tabs show a globe icon (SF Symbol `globe`) instead of the green/yellow status dot in the tab bar, and display the page title as the label (updated live from `BrowserTabState.title`).

## Menu & Toolbar Integration

### WorkspaceToolbar

"Browser" added to both the "New" and "Split" dropdown menus.

### Pane-Level "+" Menu

"Browser" added alongside Shell, Claude, Claude (continue), and Chat History.

### Keyboard Shortcut

```swift
Button("New Browser Tab") {
    NotificationCenter.default.post(name: .newBrowserRequested, object: nil)
}
.keyboardShortcut("b", modifiers: [.command, .shift])
```

### Callback Plumbing

- `WorkspaceToolbar` gets `onNewBrowser` and `onSplitBrowser` callbacks
- `PaneView` gets `onAddBrowser` callback
- `WorkspaceDetailView` gets `addBrowserTab()`, `addBrowserTabToPane(_:)`, and `splitWithBrowser()` methods

All follow existing patterns from shell/claude/history tab creation.

## URL Click Handling from Terminal

### Behavior

Clicking a URL in a terminal session opens a new browser tab in the same pane.

### Implementation

1. **Hook into Ghostty's URL callback** — `TempestTerminalView` provides a custom URL handler that overrides the default "open in system browser" behavior
2. **Route via notification** — the handler posts `.openURLInBrowserTab` with the URL and source pane ID
3. **WorkspaceDetailView receives it** — creates a new browser tab in the originating pane, navigated to the URL

### Fallback

If CEF isn't initialized or fails, fall back to `NSWorkspace.shared.open(url)`.

## Files

### New Files

- `Tempest/Browser/CEFManager.swift` — singleton, CEF lifecycle
- `Tempest/Browser/CEFBridge.h/.mm` — Objective-C++ wrapper around CEF C API
- `Tempest/Browser/CEFBrowserView.swift` — `NSViewRepresentable` wrapper
- `Tempest/Browser/BrowserTabView.swift` — URL bar + nav buttons + CEFBrowserView
- `Tempest/Browser/BrowserTabState.swift` — observable state for a browser tab
- `TempestHelper/` — CEF helper subprocess app bundle (renderer/GPU/utility processes)

### Modified Files

- `PaneNode.swift` — add `.browser` to `PaneTabKind`, add `browserState` to `PaneTab`
- `PaneView.swift` — render browser tabs in keep-alive ForEach, globe icon in tab bar, "Browser" in + menu
- `WorkspaceDetailView.swift` — add browser tab creation methods, handle `.openURLInBrowserTab`
- `TempestApp.swift` — add Cmd+Shift+B shortcut, `.newBrowserRequested` notification
- `SessionStateManager.swift` — add `.browser` to `PaneTabKindState`, `browserURL` to `PaneTabState`, restore logic
- `TempestTerminalView.swift` — intercept URL clicks, route to browser tab
- `project.yml` — add CEF framework dependency
