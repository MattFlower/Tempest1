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
