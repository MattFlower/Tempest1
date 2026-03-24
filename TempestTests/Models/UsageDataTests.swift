import XCTest
@testable import Tempest

final class UsageDataTests: XCTestCase {

    // MARK: - Slug Conversion

    func testPathToSlug() {
        let path = "/Users/mflower/tempest/workspaces/code-Tempest/footer"
        XCTAssertEqual(UsageData.projectSlug(from: path), "-Users-mflower-tempest-workspaces-code-Tempest-footer")
    }

    func testPathToSlugTrailingSlash() {
        let path = "/Users/mflower/code/"
        XCTAssertEqual(UsageData.projectSlug(from: path), "-Users-mflower-code-")
    }

    // MARK: - Token Formatting

    func testFormatTokensSmall() {
        XCTAssertEqual(UsageData.formatTokens(288), "288")
    }

    func testFormatTokensThousands() {
        XCTAssertEqual(UsageData.formatTokens(4_448), "4.4K")
    }

    func testFormatTokensMillions() {
        XCTAssertEqual(UsageData.formatTokens(12_684_109), "12.7M")
    }

    func testFormatTokensZero() {
        XCTAssertEqual(UsageData.formatTokens(0), "0")
    }

    func testFormatTokensExactThousand() {
        XCTAssertEqual(UsageData.formatTokens(1_000), "1.0K")
    }

    func testFormatTokensExactMillion() {
        XCTAssertEqual(UsageData.formatTokens(1_000_000), "1.0M")
    }
}
