# Markdown Viewer Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers-extended-cc:subagent-driven-development (if subagents available) or superpowers-extended-cc:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a markdown viewer tab type to Tempest that renders `.md` files from the workspace using WKWebView with markdown-it, highlight.js, and Mermaid.

**Architecture:** New `markdownViewer` tab kind integrated into the existing pane/tab system. Rendering uses a WKWebView NSViewRepresentable (same pattern as DiffView's `WebDiffView`). A quick-open dialog discovers `.md` files via VCS commands. File change detection uses DispatchSource. A JS→Swift annotation bridge is scaffolded for future use.

**Tech Stack:** SwiftUI, WebKit (WKWebView), markdown-it.js, highlight.js, mermaid.js

**Spec:** `docs/superpowers/specs/2026-03-24-markdown-viewer-design.md`

---

## File Structure

### New Files

| File | Responsibility |
|------|---------------|
| `Tempest/MarkdownViewer/MarkdownViewerView.swift` | Top-level SwiftUI container. Holds file path state, coordinates file watcher, renders MarkdownWebView and change banner. |
| `Tempest/MarkdownViewer/MarkdownWebView.swift` | `NSViewRepresentable` wrapping `WKWebView`. Loads HTML, handles JS→Swift annotation bridge. |
| `Tempest/MarkdownViewer/MarkdownHTMLBuilder.swift` | Builds the complete HTML string from raw markdown content. Embeds JS libraries and CSS. |
| `Tempest/MarkdownViewer/MarkdownFileWatcher.swift` | `DispatchSource`-based file watcher. Publishes change/delete events. |
| `Tempest/MarkdownViewer/MarkdownQuickOpenView.swift` | SwiftUI sheet: search field, file list, keyboard handling (Enter vs →). |
| `Tempest/MarkdownViewer/MarkdownFileFinder.swift` | Discovers `.md` files via VCS commands (`jj file list` / `git ls-files`) with fallback. |
| `Tempest/MarkdownViewer/Resources/markdown-it.min.js` | Bundled markdown-it library (downloaded). |
| `Tempest/MarkdownViewer/Resources/mermaid.min.js` | Bundled Mermaid library (downloaded). |
| `Tempest/SharedResources/highlight.min.js` | Moved from `Tempest/DiffView/Rendering/Resources/`. |
| `Tempest/SharedResources/highlight-dark.min.css` | Moved from `Tempest/DiffView/Rendering/Resources/`. |
| `TempestTests/MarkdownViewer/MarkdownHTMLBuilderTests.swift` | Tests for HTML generation. |
| `TempestTests/MarkdownViewer/MarkdownFileFinderTests.swift` | Tests for file discovery logic. |
| `TempestTests/MarkdownViewer/MarkdownFileWatcherTests.swift` | Tests for file watcher. |

### Modified Files

| File | Change |
|------|--------|
| `Tempest/Models/PaneNode.swift` | Add `.markdownViewer` to `PaneTabKind`, add `markdownFilePath: String?` to `PaneTab` |
| `Tempest/Session/SessionStateManager.swift` | Add `.markdownViewer` to `PaneTabKindState`, add `MarkdownViewerTabState`, update `PaneTabState`, update `snapshot()` |
| `Tempest/Views/PaneView.swift` | Add `onAddMarkdown` callback, add menu button, add rendering case in ZStack |
| `Tempest/Views/PaneTreeView.swift` | Thread `onAddMarkdown` callback through |
| `Tempest/Views/WorkspaceDetailView.swift` | Add `addMarkdownTabToPane()`, `addMarkdownTab()`, `splitWithMarkdown()`, quick-open state, update `restoreTab()`, update `WorkspaceToolbar` |
| `Tempest/TempestApp.swift` | Add `.markdownOpenRequested` notification, add Cmd+Shift+M keyboard shortcut |
| `Tempest/DiffView/Rendering/WebDiffRenderer.swift` | Update `loadResource` paths after highlight.js move to SharedResources |
| `TempestTests/Models/PaneNodeTests.swift` | Add test for `.markdownViewer` tab kind |
| `TempestTests/Session/SessionStateManagerTests.swift` | Add round-trip test for `markdownViewer` tab persistence |

---

## Task 1: Tab System Integration (Model Layer)

**Files:**
- Modify: `Tempest/Models/PaneNode.swift:4-8` (PaneTabKind enum)
- Modify: `Tempest/Models/PaneNode.swift:10-30` (PaneTab struct)
- Modify: `Tempest/Session/SessionStateManager.swift:17-21` (PaneTabKindState enum)
- Modify: `Tempest/Session/SessionStateManager.swift:23-41` (state structs)
- Modify: `Tempest/Session/SessionStateManager.swift:187-229` (snapshot function)
- Test: `TempestTests/Models/PaneNodeTests.swift`
- Test: `TempestTests/Session/SessionStateManagerTests.swift`

- [ ] **Step 1: Write failing test for markdownViewer tab kind**

In `TempestTests/Models/PaneNodeTests.swift`, add:

```swift
func testMarkdownViewerTabKind() {
    let tab = PaneTab(kind: .markdownViewer, label: "README.md", markdownFilePath: "/tmp/README.md")
    XCTAssertEqual(tab.kind, .markdownViewer)
    XCTAssertNil(tab.terminalState)
    XCTAssertEqual(tab.markdownFilePath, "/tmp/README.md")
}

func testDerivedStatusIgnoresMarkdownViewerTabs() {
    let mdTab = PaneTab(kind: .markdownViewer, label: "README.md", markdownFilePath: "/tmp/README.md")
    let pane = Pane(tabs: [mdTab], selectedTabID: mdTab.id)
    let node = PaneNode.leaf(pane)
    XCTAssertEqual(node.derivedWorkspaceStatus, .idle, "Markdown viewer tabs should not affect workspace status")
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/PaneNodeTests/testMarkdownViewerTabKind -destination 'platform=macOS' 2>&1 | tail -20`
Expected: Compilation failure — `.markdownViewer` and `markdownFilePath` don't exist yet.

- [ ] **Step 3: Add markdownViewer to PaneTabKind and PaneTab**

In `Tempest/Models/PaneNode.swift`:

1. Add `case markdownViewer` to `PaneTabKind` enum (line 7).
2. Add `var markdownFilePath: String?` property to `PaneTab` (after `settingsFilePath` at line 18).
3. Update the `PaneTab.init` to include `markdownFilePath: String? = nil` parameter.

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/PaneNodeTests/testMarkdownViewerTabKind -destination 'platform=macOS' 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Write failing test for markdownViewer persistence**

In `TempestTests/Session/SessionStateManagerTests.swift`, add:

```swift
func testMarkdownViewerTabStatePersistence() throws {
    let tab = PaneTabState(
        kind: .markdownViewer,
        label: "README.md",
        sessionID: nil,
        markdownViewerState: MarkdownViewerTabState(filePath: "/Users/test/repo/README.md")
    )
    let data = try JSONEncoder().encode(tab)
    let decoded = try JSONDecoder().decode(PaneTabState.self, from: data)
    XCTAssertEqual(decoded.kind, .markdownViewer)
    XCTAssertEqual(decoded.markdownViewerState?.filePath, "/Users/test/repo/README.md")
}
```

- [ ] **Step 6: Run test to verify it fails**

Expected: Compilation failure — `.markdownViewer` case, `MarkdownViewerTabState`, and `markdownViewerState` don't exist in SessionStateManager.

- [ ] **Step 7: Update SessionStateManager for markdownViewer persistence**

In `Tempest/Session/SessionStateManager.swift`:

1. Add `case markdownViewer` to `PaneTabKindState` enum (line 20).
2. Add new struct after `HistoryViewerTabState` (line 27):
```swift
struct MarkdownViewerTabState: Codable {
    let filePath: String
}
```
3. Add `let markdownViewerState: MarkdownViewerTabState?` to `PaneTabState` (after `historyViewerState`).
4. Update `PaneTabState.init` to accept `markdownViewerState: MarkdownViewerTabState? = nil`.
5. Update the `snapshot()` function (around line 191) to handle `.markdownViewer`:
```swift
case .markdownViewer: kind = .markdownViewer
```
And after the historyViewer early return (line 198), add:
```swift
if tab.kind == .markdownViewer {
    return PaneTabState(
        kind: kind,
        label: tab.label,
        sessionID: nil,
        markdownViewerState: tab.markdownFilePath.map { MarkdownViewerTabState(filePath: $0) }
    )
}
```

- [ ] **Step 8: Run persistence test to verify it passes**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/SessionStateManagerTests/testMarkdownViewerTabStatePersistence -destination 'platform=macOS' 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 9: Run all existing tests to verify nothing broke**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All tests PASS

- [ ] **Step 10: Commit**

```bash
jj describe -m "feat: add markdownViewer tab kind and persistence support"
jj new
```

---

## Task 2: Move highlight.js to SharedResources

**Files:**
- Move: `Tempest/DiffView/Rendering/Resources/highlight.min.js` → `Tempest/SharedResources/highlight.min.js`
- Move: `Tempest/DiffView/Rendering/Resources/highlight-dark.min.css` → `Tempest/SharedResources/highlight-dark.min.css`
- Modify: `Tempest/DiffView/Rendering/WebDiffRenderer.swift:163-168` (loadResource function)

- [ ] **Step 1: Create SharedResources directory and move files**

```bash
mkdir -p Tempest/SharedResources
mv Tempest/DiffView/Rendering/Resources/highlight.min.js Tempest/SharedResources/
mv Tempest/DiffView/Rendering/Resources/highlight-dark.min.css Tempest/SharedResources/
```

- [ ] **Step 2: Regenerate Xcode project**

Run: `xcodegen generate`

Since `project.yml` uses `sources: - Tempest`, the new `SharedResources/` directory is automatically included. The files will be found by `Bundle.main` regardless of subdirectory — `loadResource` looks up by name, not path.

- [ ] **Step 3: Build and run DiffView tests to verify nothing broke**

Run: `xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10`
Expected: Build succeeds. `loadResource("highlight.min", ext: "js")` still finds the file because `Bundle.main.url(forResource:withExtension:)` searches all resources regardless of directory.

- [ ] **Step 4: Commit**

```bash
jj describe -m "refactor: move highlight.js to SharedResources for reuse by MarkdownViewer"
jj new
```

---

## Task 3: Markdown Rendering Engine

**Files:**
- Create: `Tempest/MarkdownViewer/MarkdownHTMLBuilder.swift`
- Create: `Tempest/MarkdownViewer/MarkdownWebView.swift`
- Create: `Tempest/MarkdownViewer/MarkdownViewerView.swift`
- Create: `Tempest/MarkdownViewer/Resources/markdown-it.min.js` (download)
- Create: `Tempest/MarkdownViewer/Resources/mermaid.min.js` (download)
- Test: `TempestTests/MarkdownViewer/MarkdownHTMLBuilderTests.swift`

- [ ] **Step 1: Download JS libraries**

```bash
mkdir -p Tempest/MarkdownViewer/Resources
curl -L -o Tempest/MarkdownViewer/Resources/markdown-it.min.js "https://cdn.jsdelivr.net/npm/markdown-it@14/dist/markdown-it.min.js"
curl -L -o Tempest/MarkdownViewer/Resources/mermaid.min.js "https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js"
```

Verify files are non-empty: `wc -c Tempest/MarkdownViewer/Resources/*.js`

- [ ] **Step 2: Write failing test for MarkdownHTMLBuilder**

Create `TempestTests/MarkdownViewer/MarkdownHTMLBuilderTests.swift`:

```swift
import XCTest
@testable import Tempest

final class MarkdownHTMLBuilderTests: XCTestCase {

    func testBuildHTMLContainsMarkdownContent() {
        let markdown = "# Hello World\n\nThis is a test."
        let html = MarkdownHTMLBuilder.buildHTML(markdown: markdown)

        XCTAssertTrue(html.contains("<!DOCTYPE html>"), "Should produce valid HTML document")
        XCTAssertTrue(html.contains("Hello World"), "Should contain the markdown content")
        XCTAssertTrue(html.contains("markdown-it"), "Should embed markdown-it library")
    }

    func testBuildHTMLContainsMermaidScript() {
        let markdown = "```mermaid\ngraph TD\n  A-->B\n```"
        let html = MarkdownHTMLBuilder.buildHTML(markdown: markdown)

        XCTAssertTrue(html.contains("mermaid"), "Should embed Mermaid library")
    }

    func testBuildHTMLEscapesBackticks() {
        let markdown = "Some `code` with backticks"
        let html = MarkdownHTMLBuilder.buildHTML(markdown: markdown)

        // Should not break the JS template literal
        XCTAssertTrue(html.contains("\\`code\\`"), "Should escape backticks for JS template literal")
    }

    func testBuildHTMLContainsBothColorSchemes() {
        let html = MarkdownHTMLBuilder.buildHTML(markdown: "test")

        XCTAssertTrue(html.contains("prefers-color-scheme: dark"), "Should have dark mode styles")
        XCTAssertTrue(html.contains("prefers-color-scheme: light"), "Should have light mode styles")
    }
}
```

- [ ] **Step 3: Run test to verify it fails**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/MarkdownHTMLBuilderTests -destination 'platform=macOS' 2>&1 | tail -20`
Expected: Compilation failure — `MarkdownHTMLBuilder` doesn't exist.

- [ ] **Step 4: Implement MarkdownHTMLBuilder**

Create `Tempest/MarkdownViewer/MarkdownHTMLBuilder.swift`:

```swift
import Foundation

enum MarkdownHTMLBuilder {

    static func buildHTML(markdown: String) -> String {
        let hljsContent = loadResource("highlight.min", ext: "js") ?? ""
        let hljsCssDark = loadResource("highlight-dark.min", ext: "css") ?? ""
        let markdownItContent = loadResource("markdown-it.min", ext: "js") ?? ""
        let mermaidContent = loadResource("mermaid.min", ext: "js") ?? ""

        let escapedMarkdown = markdown
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")

        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
        /* Wrap highlight.js dark theme in media query so it only applies in dark mode */
        @media (prefers-color-scheme: dark) {
            \(hljsCssDark)
        }
        /* Light mode: highlight.js uses sensible defaults without a theme CSS, so no override needed */

        :root {
            color-scheme: light dark;
        }

        @media (prefers-color-scheme: light) {
            :root {
                --bg: #ffffff;
                --text: #1a1a1a;
                --text-secondary: #555;
                --code-bg: #f5f5f5;
                --code-border: #e0e0e0;
                --blockquote-border: #ddd;
                --blockquote-text: #666;
                --link: #0066cc;
                --table-border: #ddd;
                --table-stripe: #f9f9f9;
                --hr: #ddd;
            }
        }

        @media (prefers-color-scheme: dark) {
            :root {
                --bg: #1e1e2e;
                --text: #cdd6f4;
                --text-secondary: #a6adc8;
                --code-bg: #181825;
                --code-border: #313244;
                --blockquote-border: #45475a;
                --blockquote-text: #a6adc8;
                --link: #89b4fa;
                --table-border: #45475a;
                --table-stripe: #1a1a2e;
                --hr: #45475a;
            }
        }

        body {
            margin: 0;
            padding: 24px 32px;
            background: var(--bg);
            color: var(--text);
            font-family: -apple-system, BlinkMacSystemFont, 'SF Pro Text', system-ui, sans-serif;
            font-size: 15px;
            line-height: 1.7;
            -webkit-font-smoothing: antialiased;
        }

        h1, h2, h3, h4, h5, h6 {
            margin-top: 1.5em;
            margin-bottom: 0.5em;
            font-weight: 600;
        }
        h1 { font-size: 2em; border-bottom: 1px solid var(--hr); padding-bottom: 0.3em; }
        h2 { font-size: 1.5em; border-bottom: 1px solid var(--hr); padding-bottom: 0.3em; }
        h3 { font-size: 1.25em; }

        a { color: var(--link); text-decoration: none; }
        a:hover { text-decoration: underline; }

        code {
            font-family: 'SF Mono', 'Menlo', 'Consolas', monospace;
            font-size: 0.9em;
            background: var(--code-bg);
            padding: 0.15em 0.4em;
            border-radius: 4px;
            border: 1px solid var(--code-border);
        }

        pre {
            background: var(--code-bg);
            border: 1px solid var(--code-border);
            border-radius: 8px;
            padding: 16px;
            overflow-x: auto;
        }
        pre code {
            background: none;
            border: none;
            padding: 0;
            font-size: 13px;
            line-height: 1.5;
        }

        blockquote {
            margin: 1em 0;
            padding: 0.5em 1em;
            border-left: 4px solid var(--blockquote-border);
            color: var(--blockquote-text);
        }

        table {
            border-collapse: collapse;
            width: 100%;
            margin: 1em 0;
        }
        th, td {
            border: 1px solid var(--table-border);
            padding: 8px 12px;
            text-align: left;
        }
        tr:nth-child(even) { background: var(--table-stripe); }

        hr { border: none; border-top: 1px solid var(--hr); margin: 2em 0; }

        img { max-width: 100%; height: auto; border-radius: 4px; }

        ul, ol { padding-left: 2em; }
        li { margin-bottom: 0.3em; }

        /* Task lists */
        .task-list-item { list-style: none; margin-left: -1.5em; }
        .task-list-item input { margin-right: 0.5em; }

        .mermaid { text-align: center; margin: 1em 0; }
        </style>
        </head>
        <body>
        <div id="content"></div>

        <script>\(hljsContent)</script>
        <script>\(markdownItContent)</script>
        <script>
        const rawMarkdown = `\(escapedMarkdown)`;
        const md = window.markdownit({
            html: true,
            linkify: true,
            typographer: true,
            highlight: function(str, lang) {
                if (lang && typeof hljs !== 'undefined') {
                    try {
                        const result = hljs.highlight(str, { language: lang, ignoreIllegals: true });
                        return result.value;
                    } catch(e) {}
                }
                if (typeof hljs !== 'undefined') {
                    try {
                        const result = hljs.highlightAuto(str);
                        return result.value;
                    } catch(e) {}
                }
                return '';
            }
        });
        document.getElementById('content').innerHTML = md.render(rawMarkdown);
        </script>
        <script>\(mermaidContent)</script>
        <script>
        if (typeof mermaid !== 'undefined') {
            mermaid.initialize({
                startOnLoad: false,
                theme: window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'default'
            });
            document.querySelectorAll('pre > code.language-mermaid').forEach(function(el) {
                const pre = el.parentElement;
                const div = document.createElement('div');
                div.className = 'mermaid';
                div.textContent = el.textContent;
                pre.replaceWith(div);
            });
            mermaid.run();
        }
        </script>
        <script>
        // Annotation bridge: detect text selection
        document.addEventListener('mouseup', function() {
            const selection = window.getSelection();
            const text = selection.toString().trim();
            if (text && window.webkit && window.webkit.messageHandlers.annotation) {
                const range = selection.getRangeAt(0);
                const rect = range.getBoundingClientRect();
                window.webkit.messageHandlers.annotation.postMessage({
                    type: 'selection',
                    text: text,
                    x: rect.x,
                    y: rect.y,
                    width: rect.width,
                    height: rect.height
                });
            }
        });
        </script>
        </body>
        </html>
        """
    }

    private static func loadResource(_ name: String, ext: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
```

- [ ] **Step 5: Run MarkdownHTMLBuilder tests**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/MarkdownHTMLBuilderTests -destination 'platform=macOS' 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 6: Implement MarkdownWebView**

Create `Tempest/MarkdownViewer/MarkdownWebView.swift`:

```swift
import SwiftUI
import WebKit

struct MarkdownWebView: NSViewRepresentable {
    let markdown: String
    let onAnnotation: ((AnnotationMessage) -> Void)?
    var onWebViewCreated: ((WKWebView) -> Void)?

    struct AnnotationMessage {
        let type: String
        let text: String?
        let x: CGFloat?
        let y: CGFloat?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onAnnotation: onAnnotation)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        config.userContentController.add(context.coordinator, name: "annotation")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.lastMarkdown = markdown
        loadContent(in: webView)
        onWebViewCreated?(webView)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        // Only reload if content actually changed — prevents flicker from unrelated state changes
        guard markdown != context.coordinator.lastMarkdown else { return }
        context.coordinator.lastMarkdown = markdown
        loadContent(in: webView)
    }

    private func loadContent(in webView: WKWebView) {
        let html = MarkdownHTMLBuilder.buildHTML(markdown: markdown)
        webView.loadHTMLString(html, baseURL: nil)
    }

    class Coordinator: NSObject, WKScriptMessageHandler {
        let onAnnotation: ((AnnotationMessage) -> Void)?
        var lastMarkdown: String = ""

        init(onAnnotation: ((AnnotationMessage) -> Void)?) {
            self.onAnnotation = onAnnotation
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let dict = message.body as? [String: Any],
                  let type = dict["type"] as? String else { return }

            let msg = AnnotationMessage(
                type: type,
                text: dict["text"] as? String,
                x: dict["x"] as? CGFloat,
                y: dict["y"] as? CGFloat
            )
            onAnnotation?(msg)
        }
    }
}
```

- [ ] **Step 7: Implement MarkdownViewerView (minimal — no file watcher yet)**

Create `Tempest/MarkdownViewer/MarkdownViewerView.swift`:

```swift
import SwiftUI
import WebKit

struct MarkdownViewerView: View {
    let filePath: String

    @State private var markdownContent: String = ""
    @State private var loadError: String?
    @State private var fileChanged: Bool = false
    @State private var fileDeleted: Bool = false
    @State private var fileWatcher: MarkdownFileWatcher?
    @State private var webViewRef: WKWebView?

    var body: some View {
        ZStack(alignment: .top) {
            if let error = loadError {
                ContentUnavailableView(
                    "Cannot Open File",
                    systemImage: "doc.questionmark",
                    description: Text(error)
                )
            } else {
                MarkdownWebView(
                    markdown: markdownContent,
                    onAnnotation: nil,
                    onWebViewCreated: { webView in webViewRef = webView }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if fileChanged {
                changeBanner(text: "File changed on disk", showReload: true)
            }
            if fileDeleted {
                changeBanner(text: "File no longer exists", showReload: false)
            }
        }
        .onAppear {
            loadFile()
            startWatching()
        }
        .onDisappear {
            fileWatcher?.stop()
        }
    }

    private func changeBanner(text: String, showReload: Bool) -> some View {
        HStack {
            Text(text)
                .font(.caption)
            if showReload {
                Button("Reload") {
                    reloadPreservingScroll()
                    fileChanged = false
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
            Button {
                fileChanged = false
                fileDeleted = false
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.yellow.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(.top, 8)
    }

    /// Reload file content, preserving scroll position via JS scrollY save/restore.
    private func reloadPreservingScroll() {
        guard let webView = webViewRef else {
            loadFile()
            return
        }
        // Save current scroll position before reloading
        webView.evaluateJavaScript("window.scrollY") { result, _ in
            let scrollY = result as? CGFloat ?? 0
            loadFile()
            // Restore scroll position after content loads
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                webView.evaluateJavaScript("window.scrollTo(0, \(scrollY))")
            }
        }
    }

    private func loadFile() {
        do {
            markdownContent = try String(contentsOfFile: filePath, encoding: .utf8)
            loadError = nil
            fileDeleted = false
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func startWatching() {
        fileWatcher = MarkdownFileWatcher(path: filePath) { event in
            DispatchQueue.main.async {
                switch event {
                case .modified:
                    fileChanged = true
                case .deleted:
                    fileDeleted = true
                    fileChanged = false
                }
            }
        }
        fileWatcher?.start()
    }
}
```

- [ ] **Step 8: Regenerate Xcode project and build**

Run: `xcodegen generate && xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10`
Expected: Build succeeds (MarkdownFileWatcher doesn't exist yet — the view references it but won't compile until Task 4). If this blocks, stub `MarkdownFileWatcher` as an empty class first.

Note: If the build fails due to missing `MarkdownFileWatcher`, create a minimal stub:

```swift
// Tempest/MarkdownViewer/MarkdownFileWatcher.swift (stub)
import Foundation

enum FileWatcherEvent {
    case modified
    case deleted
}

class MarkdownFileWatcher {
    init(path: String, onChange: @escaping (FileWatcherEvent) -> Void) {}
    func start() {}
    func stop() {}
}
```

- [ ] **Step 9: Run all tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All tests PASS

- [ ] **Step 10: Commit**

```bash
jj describe -m "feat: add markdown rendering engine (MarkdownHTMLBuilder, MarkdownWebView, MarkdownViewerView)"
jj new
```

---

## Task 4: File Change Detection

**Files:**
- Create: `Tempest/MarkdownViewer/MarkdownFileWatcher.swift` (replace stub if created)
- Test: `TempestTests/MarkdownViewer/MarkdownFileWatcherTests.swift`

- [ ] **Step 1: Write failing test for MarkdownFileWatcher**

Create `TempestTests/MarkdownViewer/MarkdownFileWatcherTests.swift`:

```swift
import XCTest
@testable import Tempest

final class MarkdownFileWatcherTests: XCTestCase {

    func testDetectsFileModification() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let filePath = tempDir.appendingPathComponent("test.md").path
        try "initial".write(toFile: filePath, atomically: true, encoding: .utf8)

        let expectation = expectation(description: "File modification detected")

        let watcher = MarkdownFileWatcher(path: filePath) { event in
            if case .modified = event {
                expectation.fulfill()
            }
        }
        watcher.start()

        // Modify the file after a brief delay
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            try? "modified".write(toFile: filePath, atomically: true, encoding: .utf8)
        }

        wait(for: [expectation], timeout: 3.0)
        watcher.stop()
    }

    func testDetectsFileDeletion() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let filePath = tempDir.appendingPathComponent("test.md").path
        try "content".write(toFile: filePath, atomically: true, encoding: .utf8)

        let expectation = expectation(description: "File deletion detected")

        let watcher = MarkdownFileWatcher(path: filePath) { event in
            if case .deleted = event {
                expectation.fulfill()
            }
        }
        watcher.start()

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            try? FileManager.default.removeItem(atPath: filePath)
        }

        wait(for: [expectation], timeout: 3.0)
        watcher.stop()
    }

    func testStopPreventsCallbacks() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let filePath = tempDir.appendingPathComponent("test.md").path
        try "initial".write(toFile: filePath, atomically: true, encoding: .utf8)

        var callbackCount = 0
        let watcher = MarkdownFileWatcher(path: filePath) { _ in
            callbackCount += 1
        }
        watcher.start()
        watcher.stop()

        // Modify after stopping
        try "modified".write(toFile: filePath, atomically: true, encoding: .utf8)

        // Wait briefly and verify no callbacks fired
        let expectation = expectation(description: "Wait")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)
        XCTAssertEqual(callbackCount, 0)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: Fails because `MarkdownFileWatcher` is a stub (if created) or doesn't exist.

- [ ] **Step 3: Implement MarkdownFileWatcher**

Create (or replace stub) `Tempest/MarkdownViewer/MarkdownFileWatcher.swift`:

```swift
import Foundation

enum FileWatcherEvent {
    case modified
    case deleted
}

class MarkdownFileWatcher {
    private let path: String
    private let onChange: (FileWatcherEvent) -> Void
    private var source: DispatchSourceFileSystemObject?

    init(path: String, onChange: @escaping (FileWatcherEvent) -> Void) {
        self.path = path
        self.onChange = onChange
    }

    func start() {
        stop()

        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            onChange(.deleted)
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename],
            queue: DispatchQueue.global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                self.onChange(.deleted)
                self.stop()
            } else if flags.contains(.write) {
                self.onChange(.modified)
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        self.source = source
        source.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    deinit {
        stop()
    }
}
```

- [ ] **Step 4: Run file watcher tests**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/MarkdownFileWatcherTests -destination 'platform=macOS' 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Run all tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All PASS

- [ ] **Step 6: Commit**

```bash
jj describe -m "feat: add MarkdownFileWatcher for detecting file changes on disk"
jj new
```

---

## Task 5: Markdown File Finder

**Files:**
- Create: `Tempest/MarkdownViewer/MarkdownFileFinder.swift`
- Test: `TempestTests/MarkdownViewer/MarkdownFileFinderTests.swift`

- [ ] **Step 1: Write failing test for MarkdownFileFinder**

Create `TempestTests/MarkdownViewer/MarkdownFileFinderTests.swift`:

```swift
import XCTest
@testable import Tempest

final class MarkdownFileFinderTests: XCTestCase {

    func testFallbackFindsMarkdownFiles() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Create some .md files
        try "# README".write(to: tempDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let subDir = tempDir.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try "# Guide".write(to: subDir.appendingPathComponent("guide.md"), atomically: true, encoding: .utf8)

        // Create a non-md file (should be excluded)
        try "code".write(to: tempDir.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)

        let finder = MarkdownFileFinder(workspacePath: tempDir)
        let files = await finder.findMarkdownFiles()

        XCTAssertEqual(files.count, 2)
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("README.md") }))
        XCTAssertTrue(files.contains(where: { $0.hasSuffix("guide.md") }))
    }

    func testFallbackExcludesNodeModules() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try "# README".write(to: tempDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let nodeModules = tempDir.appendingPathComponent("node_modules/pkg")
        try FileManager.default.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        try "# Package".write(to: nodeModules.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        let finder = MarkdownFileFinder(workspacePath: tempDir)
        let files = await finder.findMarkdownFiles()

        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(files[0].hasSuffix("README.md"))
        XCTAssertFalse(files[0].contains("node_modules"))
    }

    func testFilterMatchesFilename() {
        let files = ["/repo/README.md", "/repo/docs/guide.md", "/repo/CHANGELOG.md"]
        let filtered = MarkdownFileFinder.filter(files: files, query: "guide")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertTrue(filtered[0].hasSuffix("guide.md"))
    }

    func testFilterMatchesPath() {
        let files = ["/repo/README.md", "/repo/docs/guide.md", "/repo/CHANGELOG.md"]
        let filtered = MarkdownFileFinder.filter(files: files, query: "docs")
        XCTAssertEqual(filtered.count, 1)
        XCTAssertTrue(filtered[0].hasSuffix("guide.md"))
    }

    func testFilterEmptyQueryReturnsAll() {
        let files = ["/repo/README.md", "/repo/docs/guide.md"]
        let filtered = MarkdownFileFinder.filter(files: files, query: "")
        XCTAssertEqual(filtered.count, 2)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: Compilation failure — `MarkdownFileFinder` doesn't exist.

- [ ] **Step 3: Implement MarkdownFileFinder**

Create `Tempest/MarkdownViewer/MarkdownFileFinder.swift`:

```swift
import Foundation

class MarkdownFileFinder {
    let workspacePath: URL

    init(workspacePath: URL) {
        self.workspacePath = workspacePath
    }

    /// Find all .md files in the workspace.
    /// Tries VCS-based discovery first (jj file list / git ls-files), falls back to directory scan.
    func findMarkdownFiles() async -> [String] {
        if let vcsFiles = await findViaVCS() {
            return vcsFiles
        }
        return findViaDirectoryScan()
    }

    /// Try VCS-based file listing.
    private func findViaVCS() async -> [String]? {
        // Try jj first
        let jjDir = workspacePath.appendingPathComponent(".jj")
        if FileManager.default.fileExists(atPath: jjDir.path) {
            if let files = runCommand("jj", args: ["file", "list"], in: workspacePath) {
                return files.filter { $0.hasSuffix(".md") }
                    .map { workspacePath.appendingPathComponent($0).path }
            }
        }

        // Try git
        let gitDir = workspacePath.appendingPathComponent(".git")
        if FileManager.default.fileExists(atPath: gitDir.path) {
            if let files = runCommand("git", args: ["ls-files", "*.md"], in: workspacePath) {
                return files.map { workspacePath.appendingPathComponent($0).path }
            }
        }

        return nil
    }

    private func runCommand(_ command: String, args: [String], in directory: URL) -> [String]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + args
        process.currentDirectoryURL = directory

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard let output = String(data: data, encoding: .utf8) else { return nil }
            return output.components(separatedBy: "\n").filter { !$0.isEmpty }
        } catch {
            return nil
        }
    }

    /// Fallback: recursive directory scan with hardcoded exclusions.
    private func findViaDirectoryScan() -> [String] {
        let excludedDirs: Set<String> = ["node_modules", ".build", ".git", ".jj", ".svn", "Pods", "DerivedData"]
        var results: [String] = []

        let enumerator = FileManager.default.enumerator(
            at: workspacePath,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        while let url = enumerator?.nextObject() as? URL {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if excludedDirs.contains(url.lastPathComponent) {
                    enumerator?.skipDescendants()
                    continue
                }
            } else if url.pathExtension.lowercased() == "md" {
                results.append(url.path)
            }
        }

        return results
    }

    /// Filter files by a search query (matches filename and relative path, case-insensitive).
    static func filter(files: [String], query: String) -> [String] {
        guard !query.isEmpty else { return files }
        let lowered = query.lowercased()
        return files.filter { path in
            path.lowercased().contains(lowered)
        }
    }
}
```

- [ ] **Step 4: Run file finder tests**

Run: `xcodebuild test -scheme Tempest -only-testing TempestTests/MarkdownFileFinderTests -destination 'platform=macOS' 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Run all tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All PASS

- [ ] **Step 6: Commit**

```bash
jj describe -m "feat: add MarkdownFileFinder for VCS-aware .md file discovery"
jj new
```

---

## Task 6: Quick-Open Dialog

**Files:**
- Create: `Tempest/MarkdownViewer/MarkdownQuickOpenView.swift`

- [ ] **Step 1: Implement MarkdownQuickOpenView**

Create `Tempest/MarkdownViewer/MarkdownQuickOpenView.swift`:

```swift
import SwiftUI

struct MarkdownQuickOpenView: View {
    let workspacePath: URL
    let onOpenInTab: (String) -> Void
    let onOpenInPane: (String) -> Void
    let onDismiss: () -> Void

    @State private var searchQuery: String = ""
    @State private var allFiles: [String] = []
    @State private var isLoading: Bool = true
    @State private var selectedIndex: Int = 0

    private var filteredFiles: [String] {
        MarkdownFileFinder.filter(files: allFiles, query: searchQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search field
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search markdown files...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .onSubmit {
                        openSelected(inPane: false)
                    }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05))

            Divider()

            // File list
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredFiles.isEmpty {
                Text("No markdown files found")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(Array(filteredFiles.enumerated()), id: \.offset) { index, filePath in
                        FileRow(
                            filePath: filePath,
                            workspacePath: workspacePath.path,
                            isSelected: index == selectedIndex
                        )
                        .id(index)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedIndex = index
                            openSelected(inPane: false)
                        }
                    }
                    .listStyle(.plain)
                    .onChange(of: selectedIndex) { _, newValue in
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }

            Divider()

            // Hint bar
            HStack {
                Text("↵ Open in tab")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("│")
                    .foregroundStyle(.quaternary)
                Text("→ Open in pane")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("esc to close")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.03))
        }
        .frame(width: 500, height: 400)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onAppear {
            loadFiles()
        }
        .onKeyPress(.upArrow) {
            if selectedIndex > 0 { selectedIndex -= 1 }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if selectedIndex < filteredFiles.count - 1 { selectedIndex += 1 }
            return .handled
        }
        .onKeyPress(.rightArrow) {
            openSelected(inPane: true)
            return .handled
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
        .onChange(of: searchQuery) { _, _ in
            selectedIndex = 0
        }
    }

    private func loadFiles() {
        let finder = MarkdownFileFinder(workspacePath: workspacePath)
        Task {
            let files = await finder.findMarkdownFiles()
            await MainActor.run {
                allFiles = files
                isLoading = false
            }
        }
    }

    private func openSelected(inPane: Bool) {
        guard !filteredFiles.isEmpty, selectedIndex < filteredFiles.count else { return }
        let path = filteredFiles[selectedIndex]
        if inPane {
            onOpenInPane(path)
        } else {
            onOpenInTab(path)
        }
    }
}

private struct FileRow: View {
    let filePath: String
    let workspacePath: String
    let isSelected: Bool

    private var relativePath: String {
        if filePath.hasPrefix(workspacePath) {
            let start = filePath.index(filePath.startIndex, offsetBy: workspacePath.count + 1)
            return String(filePath[start...])
        }
        return filePath
    }

    private var fileName: String {
        (filePath as NSString).lastPathComponent
    }

    private var directory: String {
        let rel = relativePath
        let dir = (rel as NSString).deletingLastPathComponent
        return dir.isEmpty ? "" : dir
    }

    var body: some View {
        HStack {
            Image(systemName: "doc.text")
                .foregroundStyle(.secondary)
                .font(.system(size: 12))
            VStack(alignment: .leading, spacing: 1) {
                Text(fileName)
                    .font(.system(size: 13, weight: .medium))
                if !directory.isEmpty {
                    Text(directory)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
    }
}
```

- [ ] **Step 2: Regenerate Xcode project and build**

Run: `xcodegen generate && xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10`
Expected: Build succeeds.

- [ ] **Step 3: Commit**

```bash
jj describe -m "feat: add MarkdownQuickOpenView with searchable file picker"
jj new
```

---

## Task 7: Wire Everything Into the App

**Files:**
- Modify: `Tempest/TempestApp.swift:3-21` (notification names)
- Modify: `Tempest/TempestApp.swift:175-195` (keyboard shortcuts)
- Modify: `Tempest/Views/PaneView.swift:45-57,145-161` (callbacks and menu)
- Modify: `Tempest/Views/PaneTreeView.swift:3-19,62-99` (callback threading)
- Modify: `Tempest/Views/WorkspaceDetailView.swift` (multiple sections)

- [ ] **Step 1: Add notification name**

In `Tempest/TempestApp.swift`, add to the `Notification.Name` extension (after line 17):

```swift
static let markdownOpenRequested = Notification.Name("markdownOpenRequested")
```

- [ ] **Step 2: Add keyboard shortcut**

In `Tempest/TempestApp.swift`, after the "Chat History" button (around line 189), add:

```swift
Button("Open Markdown") {
    NotificationCenter.default.post(name: .markdownOpenRequested, object: nil)
}
.keyboardShortcut("m", modifiers: [.command, .shift])
```

- [ ] **Step 3: Add onAddMarkdown callback to PaneView**

In `Tempest/Views/PaneView.swift`:

1. Add property after `onAddHistory` (line 56):
```swift
let onAddMarkdown: () -> Void
```

2. Add menu button after "Chat History" (line 149):
```swift
Button("Markdown File") { onAddMarkdown() }
```

- [ ] **Step 4: Thread callback through PaneTreeView**

In `Tempest/Views/PaneTreeView.swift`:

1. Add property after `onAddHistory` (line 15):
```swift
let onAddMarkdown: (UUID) -> Void
```

2. In `nodeContent(for:)` where PaneView is created (line 66), add:
```swift
onAddMarkdown: { onAddMarkdown(pane.id) },
```

3. In the recursive PaneTreeView init (line 81), add:
```swift
onAddMarkdown: onAddMarkdown,
```

- [ ] **Step 5: Add markdown tab management to WorkspaceDetailView**

In `Tempest/Views/WorkspaceDetailView.swift`:

1. Add state for quick-open (after `@State private var viewMode`, line 20):
```swift
@State private var showMarkdownQuickOpen = false
```

2. Add `addMarkdownTabToPane` (after `addHistoryTabToPane`, line 335):
```swift
private func addMarkdownTabToPane(_ paneID: UUID, filePath: String) {
    let fileName = (filePath as NSString).lastPathComponent
    let tab = PaneTab(kind: .markdownViewer, label: fileName, markdownFilePath: filePath)
    rootNode = rootNode?.updatingPane(id: paneID) { pane in
        pane.tabs.append(tab)
        pane.selectedTabID = tab.id
    }
    focusedPaneID = paneID
    syncPaneStateToManager()
}
```

3. Add `addMarkdownTab` (top-level, adds to focused pane):
```swift
private func addMarkdownTab(filePath: String) {
    let fileName = (filePath as NSString).lastPathComponent
    let tab = PaneTab(kind: .markdownViewer, label: fileName, markdownFilePath: filePath)
    addTabToFocusedPane(tab)
    syncPaneStateToManager()
}
```

4. Add `splitWithMarkdown` (after `splitWithHistory`, line 509):
```swift
private func splitWithMarkdown(filePath: String) {
    let focusedID = focusedPaneID ?? rootNode?.allPanes.first?.id
    guard let afterID = focusedID else { return }

    if isMaximized {
        isMaximized = false
        maximizedPaneID = nil
    }

    let fileName = (filePath as NSString).lastPathComponent
    let tab = PaneTab(kind: .markdownViewer, label: fileName, markdownFilePath: filePath)
    let newPane = Pane(tabs: [tab], selectedTabID: tab.id)

    if let node = rootNode {
        rootNode = node.addingPane(newPane, after: afterID)
    } else {
        rootNode = .leaf(newPane)
    }
    focusedPaneID = newPane.id
    syncPaneStateToManager()
}
```

5. Update `restoreTab` (line 657) to handle `.markdownViewer`:
```swift
case .markdownViewer:
    guard let filePath = state.markdownViewerState?.filePath else { return nil }
    return PaneTab(kind: .markdownViewer, label: state.label, markdownFilePath: filePath)
```

6. Add `.markdownOpenRequested` notification handler (after `.chatHistoryRequested` handler, line 141):
```swift
.onReceive(NotificationCenter.default.publisher(for: .markdownOpenRequested)) { _ in
    guard isSelected else { return }
    showMarkdownQuickOpen = true
}
```

7. Add the quick-open sheet (after the `.confirmationDialog`, around line 58):
```swift
.sheet(isPresented: $showMarkdownQuickOpen) {
    MarkdownQuickOpenView(
        workspacePath: workspace.path,
        onOpenInTab: { filePath in
            showMarkdownQuickOpen = false
            addMarkdownTab(filePath: filePath)
        },
        onOpenInPane: { filePath in
            showMarkdownQuickOpen = false
            splitWithMarkdown(filePath: filePath)
        },
        onDismiss: {
            showMarkdownQuickOpen = false
        }
    )
}
```

8. Add `onAddMarkdown` to the PaneTreeView in `terminalContent` (after `onAddHistory`, line 173):
```swift
onAddMarkdown: { paneID in showMarkdownQuickOpen = true },
```

(Note: the quick-open dialog handles both tab and pane opening, so the per-pane callback just shows the dialog.)

- [ ] **Step 6: Update WorkspaceToolbar menus**

In the `WorkspaceToolbar`:

1. Add callback: `let onNewMarkdown: () -> Void`
2. Add `let onSplitMarkdown: () -> Void`
3. In the "New" menu, add: `Button("Markdown File") { onNewMarkdown() }`
4. In the "Split" menu, add: `Button("Markdown File") { onSplitMarkdown() }`
5. Update the `WorkspaceToolbar(...)` call in `WorkspaceDetailView` to pass:
```swift
onNewMarkdown: { showMarkdownQuickOpen = true },
onSplitMarkdown: { showMarkdownQuickOpen = true },
```

- [ ] **Step 7: Add MarkdownViewerView rendering in PaneView**

In `Tempest/Views/PaneView.swift`, in the ZStack (after the historyViewer block, around line 86):

```swift
if tab.kind == .markdownViewer, let filePath = tab.markdownFilePath {
    MarkdownViewerView(filePath: filePath)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(tab.id)
}
```

Also update the fallback ProgressView condition (line 101) to exclude `.markdownViewer`:
```swift
} else if tab.terminalState == nil && tab.kind != .historyViewer && tab.kind != .markdownViewer {
```

- [ ] **Step 8: Regenerate Xcode project and build**

Run: `xcodegen generate && xcodebuild build -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -10`
Expected: Build succeeds.

- [ ] **Step 9: Run all tests**

Run: `xcodebuild test -scheme Tempest -destination 'platform=macOS' 2>&1 | tail -30`
Expected: All PASS

- [ ] **Step 10: Commit**

```bash
jj describe -m "feat: wire markdown viewer into app (menus, shortcuts, quick-open, tab rendering)"
jj new
```

---

## Task 8: Manual Verification

- [ ] **Step 1: Build and launch the app**

Run: `xcodebuild build -scheme Tempest -configuration Debug -destination 'platform=macOS' 2>&1 | tail -5`
Then launch the app.

- [ ] **Step 2: Verify quick-open dialog**

Press Cmd+Shift+M. Verify:
- Dialog appears with search field
- .md files from the workspace are listed
- Typing filters the list
- Enter opens in a tab
- Right arrow opens in a new pane
- Escape closes the dialog

- [ ] **Step 3: Verify markdown rendering**

Open a markdown file. Verify:
- Headings, lists, code blocks, links render correctly
- Syntax highlighting works in code blocks
- Tables render
- Light/dark mode works (toggle System Preferences → Appearance)

- [ ] **Step 4: Verify file change detection**

With a markdown file open in the viewer, edit the file externally. Verify:
- "File changed on disk" banner appears
- Reload button re-renders with new content
- Dismiss button hides the banner

- [ ] **Step 5: Verify tab persistence**

Open a markdown file, quit and relaunch the app. Verify:
- The markdown viewer tab is restored with the correct file

- [ ] **Step 6: Verify Mermaid diagrams**

Open a markdown file containing a Mermaid diagram (e.g., ` ```mermaid\ngraph TD\n  A-->B\n``` `). Verify the diagram renders visually.

- [ ] **Step 7: Final commit if any fixes were needed**

```bash
jj describe -m "fix: address issues found during manual verification"
jj new
```
