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
