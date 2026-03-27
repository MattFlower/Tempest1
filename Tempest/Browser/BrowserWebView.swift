import SwiftUI
import WebKit

/// Wraps a WKWebView for use in SwiftUI, updating BrowserTabState via WKNavigationDelegate.
struct BrowserWebView: NSViewRepresentable {
    let browserState: BrowserTabState

    func makeNSView(context: Context) -> WKWebView {
        let webView = browserState.webView
        webView.navigationDelegate = context.coordinator
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        // Navigation is driven by BrowserTabState, not by updateNSView
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(browserState: browserState)
    }

    class Coordinator: NSObject, WKNavigationDelegate {
        let browserState: BrowserTabState
        private var titleObservation: NSKeyValueObservation?
        private var urlObservation: NSKeyValueObservation?
        private var loadingObservation: NSKeyValueObservation?
        private var canGoBackObservation: NSKeyValueObservation?
        private var canGoForwardObservation: NSKeyValueObservation?

        init(browserState: BrowserTabState) {
            self.browserState = browserState
            super.init()

            let webView = browserState.webView

            titleObservation = webView.observe(\.title) { [weak self] webView, _ in
                DispatchQueue.main.async {
                    self?.browserState.title = webView.title ?? "New Tab"
                }
            }

            urlObservation = webView.observe(\.url) { [weak self] webView, _ in
                DispatchQueue.main.async {
                    guard let self, self.browserState.failedURL == nil else { return }
                    self.browserState.currentURL = webView.url?.absoluteString ?? ""
                }
            }

            loadingObservation = webView.observe(\.isLoading) { [weak self] webView, _ in
                DispatchQueue.main.async {
                    self?.browserState.isLoading = webView.isLoading
                }
            }

            canGoBackObservation = webView.observe(\.canGoBack) { [weak self] webView, _ in
                DispatchQueue.main.async {
                    self?.browserState.canGoBack = webView.canGoBack
                }
            }

            canGoForwardObservation = webView.observe(\.canGoForward) { [weak self] webView, _ in
                DispatchQueue.main.async {
                    self?.browserState.canGoForward = webView.canGoForward
                }
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.browserState.errorMessage = nil
                self.browserState.failedURL = nil
            }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.browserState.pendingURL = nil
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.browserState.failedURL = self.browserState.pendingURL
                self.browserState.errorMessage = error.localizedDescription
                // Restore the URL bar to show what the user typed
                if let attempted = self.browserState.pendingURL {
                    self.browserState.currentURL = attempted
                }
                self.browserState.pendingURL = nil
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.browserState.failedURL = self.browserState.pendingURL
                self.browserState.errorMessage = error.localizedDescription
                if let attempted = self.browserState.pendingURL {
                    self.browserState.currentURL = attempted
                }
                self.browserState.pendingURL = nil
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if let httpResponse = navigationResponse.response as? HTTPURLResponse,
               httpResponse.statusCode >= 400 {
                await MainActor.run {
                    self.browserState.errorMessage = "HTTP \(httpResponse.statusCode) — \(HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode))"
                }
            }
            return .allow
        }
    }
}
