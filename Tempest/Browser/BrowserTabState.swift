import Foundation
import WebKit

@MainActor @Observable
class BrowserTabState {
    var currentURL: String = ""
    var title: String = "New Tab"
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var isLoading: Bool = false
    var shouldFocusURLBar: Bool = false
    var errorMessage: String?
    /// The URL the user attempted to load (kept across provisional failures so the
    /// error page and URL bar can show what was actually typed).
    var failedURL: String?
    var pendingURL: String?
    var isFindBarVisible: Bool = false
    var findText: String = ""
    var findHasMatch: Bool = true
    let webView: WKWebView

    init() {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = true
        self.webView = WKWebView(frame: .zero, configuration: config)
    }

    func loadURL(_ urlString: String) {
        var url = urlString
        if !url.contains("://") {
            url = "https://" + url
        }
        guard let parsed = URL(string: url) else { return }
        let urlStr = parsed.absoluteString
        currentURL = urlStr
        pendingURL = urlStr
        failedURL = nil
        webView.load(URLRequest(url: parsed))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() {
        if let url = failedURL {
            loadURL(url)
        } else {
            webView.reload()
        }
    }

    func findInPage(_ text: String, backwards: Bool = false) {
        guard !text.isEmpty else {
            findHasMatch = true
            return
        }
        let config = WKFindConfiguration()
        config.caseSensitive = false
        config.wraps = true
        config.backwards = backwards
        let webView = self.webView
        Task {
            let result = try await webView.find(text, configuration: config)
            await MainActor.run {
                self.findHasMatch = result.matchFound
            }
        }
    }

    func findNext() { findInPage(findText) }
    func findPrevious() { findInPage(findText, backwards: true) }

    func dismissFind() {
        isFindBarVisible = false
        findText = ""
        findHasMatch = true
        webView.evaluateJavaScript("window.getSelection().removeAllRanges()")
    }
}
