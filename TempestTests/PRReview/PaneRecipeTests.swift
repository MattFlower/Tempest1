import XCTest
@testable import Tempest

final class PaneRecipeTests: XCTestCase {

    func testPRReviewRecipeHasThreePanes() {
        let recipe = PaneRecipe.prReview(browserURL: "https://github.com/owner/repo/pull/42")
        XCTAssertEqual(recipe.panes.count, 3)
        XCTAssertEqual(recipe.panes[0].kind, .shell)
        XCTAssertEqual(recipe.panes[1].kind, .browser)
        XCTAssertEqual(recipe.panes[1].url, "https://github.com/owner/repo/pull/42")
        XCTAssertEqual(recipe.panes[2].kind, .claude)
    }
}
