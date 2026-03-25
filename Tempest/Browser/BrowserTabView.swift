import SwiftUI

struct BrowserTabView: View {
    let state: BrowserTabState

    @State private var urlFieldText: String = ""

    var body: some View {
        VStack(spacing: 0) {
            browserToolbar
            Divider()
            BrowserWebView(browserState: state)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            urlFieldText = state.currentURL
        }
        .onChange(of: state.currentURL) { _, newURL in
            urlFieldText = newURL
        }
    }

    private var browserToolbar: some View {
        HStack(spacing: 6) {
            Button(action: { state.goBack() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .disabled(!state.canGoBack)

            Button(action: { state.goForward() }) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .disabled(!state.canGoForward)

            Button(action: { state.reload() }) {
                Image(systemName: state.isLoading ? "xmark" : "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)

            TextField("Enter URL", text: $urlFieldText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.06))
                .cornerRadius(6)
                .onSubmit {
                    navigateToURL()
                }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.03))
    }

    private func navigateToURL() {
        let url = urlFieldText.trimmingCharacters(in: .whitespaces)
        state.loadURL(url)
    }
}
