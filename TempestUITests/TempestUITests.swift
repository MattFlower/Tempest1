import XCTest

final class TempestUITests: XCTestCase {
    func testPlaceholder() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.windows.count > 0)
    }
}
