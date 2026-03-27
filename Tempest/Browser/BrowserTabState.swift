import Foundation
import WebKit

@Observable
class BrowserTabState {
    var currentURL: String = ""
    var title: String = "New Tab"
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var isLoading: Bool = false
    var shouldFocusURLBar: Bool = false
    var errorMessage: String?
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
        currentURL = parsed.absoluteString
        webView.load(URLRequest(url: parsed))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }
}
