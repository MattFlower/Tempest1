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
