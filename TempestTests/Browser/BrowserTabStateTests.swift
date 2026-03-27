import XCTest
@testable import Tempest

@MainActor
final class BrowserTabStateTests: XCTestCase {

    func testDefaultValues() {
        let state = BrowserTabState()
        XCTAssertEqual(state.currentURL, "")
        XCTAssertEqual(state.title, "New Tab")
        XCTAssertFalse(state.canGoBack)
        XCTAssertFalse(state.canGoForward)
        XCTAssertFalse(state.isLoading)
    }

    func testURLUpdate() {
        let state = BrowserTabState()
        state.currentURL = "https://example.com"
        XCTAssertEqual(state.currentURL, "https://example.com")
    }

    func testWebViewExists() {
        let state = BrowserTabState()
        XCTAssertNotNil(state.webView)
    }
}
