import Foundation

struct PaneRecipe {
    let panes: [PaneRecipeItem]

    struct PaneRecipeItem {
        let kind: PaneTabKind
        let url: String?

        init(kind: PaneTabKind, url: String? = nil) {
            self.kind = kind
            self.url = url
        }
    }

    /// Recipe for a PR review workspace: Shell | Browser (PR URL) | Claude
    static func prReview(browserURL: String) -> PaneRecipe {
        PaneRecipe(panes: [
            PaneRecipeItem(kind: .shell),
            PaneRecipeItem(kind: .browser, url: browserURL),
            PaneRecipeItem(kind: .claude),
        ])
    }
}
