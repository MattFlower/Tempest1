import SwiftUI
import WebKit

/// WKWebView-based diff renderer using diff2html.js.
/// Implements the DiffRendering protocol for swappability.
struct WebDiffRenderer: DiffRendering {
    @MainActor func makeView(fileDiff: FileDiff, rawDiff: String, displayMode: DiffDisplayMode, onOpenAtLine: ((Int?) -> Void)? = nil) -> some View {
        WebDiffView(rawDiff: rawDiff, filePath: fileDiff.path, displayMode: displayMode, onOpenAtLine: onOpenAtLine)
    }
}

/// NSViewRepresentable wrapping WKWebView for diff rendering.
struct WebDiffView: NSViewRepresentable {
    let rawDiff: String
    let filePath: String
    let displayMode: DiffDisplayMode
    var onOpenAtLine: ((Int?) -> Void)?

    class Coordinator: NSObject, WKScriptMessageHandler {
        var onOpenAtLine: ((Int?) -> Void)?
        weak var webView: WKWebView?

        func userContentController(_ controller: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == "contextMenu",
                  let body = message.body as? [String: Any] else { return }
            let line = body["line"] as? Int

            let menu = NSMenu()
            let title = line != nil ? "Open in Neovim at Line \(line!)" : "Open in Neovim"
            let item = NSMenuItem(title: title, action: #selector(openInEditor(_:)), keyEquivalent: "")
            item.representedObject = line
            item.target = self
            menu.addItem(item)

            if let webView {
                let mouseLocation = NSEvent.mouseLocation
                let viewPoint = webView.convert(webView.window?.convertPoint(fromScreen: mouseLocation) ?? .zero, from: nil)
                menu.popUp(positioning: nil, at: viewPoint, in: webView)
            }
        }

        @objc func openInEditor(_ sender: NSMenuItem) {
            let line = sender.representedObject as? Int
            onOpenAtLine?(line)
        }
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.onOpenAtLine = onOpenAtLine
        return coordinator
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        config.userContentController.add(context.coordinator, name: "contextMenu")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.webView = webView
        loadDiff(in: webView)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onOpenAtLine = onOpenAtLine
        loadDiff(in: webView)
    }

    private func loadDiff(in webView: WKWebView) {
        let html = Self.buildHTML(rawDiff: rawDiff, filePath: filePath, displayMode: displayMode)
        webView.loadHTMLString(html, baseURL: nil)
    }

    static func buildHTML(rawDiff: String, filePath: String = "", displayMode: DiffDisplayMode = .unified) -> String {
        let langMap: [String: String] = [
            "swift": "swift", "js": "javascript", "ts": "typescript",
            "py": "python", "rb": "ruby", "go": "go", "rs": "rust",
            "java": "java", "kt": "kotlin", "css": "css", "html": "xml",
            "xml": "xml", "json": "json", "yaml": "yaml", "yml": "yaml",
            "md": "markdown", "sh": "bash", "zsh": "bash", "sql": "sql",
            "c": "c", "cpp": "cpp", "h": "c", "m": "objectivec",
            "tsx": "typescript", "jsx": "javascript",
        ]
        let ext = (filePath as NSString).pathExtension.lowercased()
        let lang = langMap[ext] ?? ""
        let cssContent = loadResource("diff2html.min", ext: "css") ?? ""
        let jsContent = loadResource("diff2html.min", ext: "js") ?? ""
        let hljsContent = loadResource("highlight.min", ext: "js") ?? ""
        let hljsCssContent = loadResource("highlight-dark.min", ext: "css") ?? ""

        // JSON-encode the diff string so all special characters (backticks,
        // backslashes, quotes, newlines) are safely escaped for JavaScript.
        // Also escape "</" to prevent </script> in diff content from closing
        // our script tag early (the cause of self-referential diff breakage).
        let jsonDiff: String
        if let data = try? JSONEncoder().encode(rawDiff),
           let encoded = String(data: data, encoding: .utf8) {
            jsonDiff = encoded.replacingOccurrences(of: "</", with: "<\\/")
        } else {
            jsonDiff = "\"\""
        }

        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
        \(cssContent)
        \(hljsCssContent)

        :root {
            color-scheme: dark;
        }
        body {
            margin: 0;
            padding: 0;
            background: #1a1a2e;
            font-family: -apple-system, system-ui, sans-serif;
        }
        .d2h-wrapper {
            background: #1a1a2e;
        }
        .d2h-file-header {
            display: none;
        }
        .d2h-code-linenumber,
        .d2h-code-side-linenumber {
            background: #1a1a2e;
            color: #555;
            border-right: 1px solid #333;
        }
        .d2h-code-line,
        .d2h-code-side-line {
            background: #1a1a2e;
            color: #ccc;
        }
        .d2h-del {
            background-color: rgba(248, 67, 67, 0.12);
            border-color: rgba(248, 67, 67, 0.2);
        }
        .d2h-ins {
            background-color: rgba(40, 200, 64, 0.12);
            border-color: rgba(40, 200, 64, 0.2);
        }
        .d2h-del .d2h-code-side-linenumber {
            background-color: rgba(248, 67, 67, 0.12);
        }
        .d2h-ins .d2h-code-side-linenumber {
            background-color: rgba(40, 200, 64, 0.12);
        }
        .d2h-code-line-ctn {
            font-family: 'SF Mono', 'Menlo', 'Consolas', monospace;
            font-size: 12px;
            background: #1a1a2e;
        }
        .d2h-info {
            background: #1a2040;
            color: #668;
            border-color: #333;
        }
        .d2h-file-diff {
            border: none;
        }
        .d2h-diff-table {
            font-size: 12px;
            border-color: #333;
        }
        .d2h-diff-table td,
        .d2h-diff-table tr {
            border-color: #333;
        }
        .d2h-emptyplaceholder,
        .d2h-emptyplaceholder-code,
        .d2h-emptyplaceholder-linenumber {
            background: #1a1a2e;
            border-color: #333;
        }
        .d2h-file-side-diff {
            background: #1a1a2e;
            border-color: #333;
        }
        .d2h-side-by-side .d2h-info {
            background: #1a2040;
            color: #668;
            border-color: #333;
        }
        .d2h-files-diff {
            border-color: #333;
        }
        /* Let syntax highlighting colors show through instead of flat green/red */
        .d2h-del .d2h-code-line-ctn,
        .d2h-ins .d2h-code-line-ctn {
            color: inherit;
        }
        </style>
        </head>
        <body>
        <div id="diff-container"></div>
        <script>\(hljsContent)</script>
        <script>\(jsContent)</script>
        <script>
        const diffString = \(jsonDiff);
        const lang = '\(lang)';
        const container = document.getElementById('diff-container');
        if (diffString.trim()) {
            container.innerHTML = Diff2Html.html(diffString, {
                drawFileList: false,
                matching: 'lines',
                outputFormat: '\(displayMode.outputFormat)',
                renderNothingWhenEmpty: false
            });

            // Apply syntax highlighting to all code content spans
            if (typeof hljs !== 'undefined') {
                container.querySelectorAll('.d2h-code-line-ctn').forEach(el => {
                    const text = el.textContent;
                    if (!text || !text.trim()) return;
                    try {
                        let result;
                        if (lang) {
                            result = hljs.highlight(text, { language: lang, ignoreIllegals: true });
                        } else {
                            result = hljs.highlightAuto(text);
                        }
                        el.innerHTML = result.value;
                    } catch(e) {
                        // Leave unhighlighted on error
                    }
                });
            }
            // Scroll the first changed line to the center of the viewport
            const firstChange = container.querySelector('.d2h-del, .d2h-ins');
            if (firstChange) {
                firstChange.scrollIntoView({ block: 'center' });
            }
        } else {
            container.innerHTML = '<div style="color:#888;padding:40px;text-align:center;">No changes</div>';
        }

        // Right-click context menu — extract new-file line number and post to Swift
        document.addEventListener('contextmenu', function(e) {
            e.preventDefault();
            let lineNum = null;
            const tr = e.target.closest('tr');
            if (tr) {
                // Side-by-side mode: each side is a separate table inside its
                // own .d2h-file-side-diff. A <tr> only has one line number cell.
                const sideCell = tr.querySelector('.d2h-code-side-linenumber');
                if (sideCell) {
                    const sideContainer = tr.closest('.d2h-file-side-diff');
                    const wrapper = sideContainer?.closest('.d2h-files-diff');
                    if (wrapper) {
                        const sides = wrapper.querySelectorAll('.d2h-file-side-diff');
                        const isRightSide = sides.length >= 2 && sideContainer === sides[1];
                        if (isRightSide) {
                            const num = parseInt(sideCell.textContent.trim(), 10);
                            if (!isNaN(num)) lineNum = num;
                        } else {
                            // On old-file side — look up corresponding row on new-file side
                            const rightTable = sides[1]?.querySelector('tbody');
                            const leftTable = sides[0]?.querySelector('tbody');
                            if (leftTable && rightTable) {
                                const idx = Array.from(leftTable.children).indexOf(tr);
                                if (idx >= 0 && rightTable.children[idx]) {
                                    const rightCell = rightTable.children[idx].querySelector('.d2h-code-side-linenumber');
                                    if (rightCell) {
                                        const num = parseInt(rightCell.textContent.trim(), 10);
                                        if (!isNaN(num)) lineNum = num;
                                    }
                                }
                            }
                        }
                    }
                }
                // Unified mode: line number cell contains div.line-num2 for new-file number
                if (lineNum === null) {
                    const lineNumCell = tr.querySelector('.d2h-code-linenumber');
                    if (lineNumCell) {
                        const newNumDiv = lineNumCell.querySelector('.line-num2');
                        if (newNumDiv) {
                            const num = parseInt(newNumDiv.textContent.trim(), 10);
                            if (!isNaN(num)) lineNum = num;
                        }
                    }
                }
            }
            window.webkit.messageHandlers.contextMenu.postMessage({
                line: lineNum
            });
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
