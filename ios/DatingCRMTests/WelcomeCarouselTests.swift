import Testing
@testable import DatingCRM

// The carousel opens on the brand and ends on autonomy, one idea per page, in the voice rules (no exclamation marks).
struct WelcomeCarouselTests {
    @Test func fourPagesFromTheBrandToAutonomy() {
        #expect(WelcomeCarousel.pages.map(\.art) == [.mark, .review, .pipeline, .autonomy])
    }

    @Test func theAutonomyPageSaysItCanBeChanged() {
        #expect(WelcomeCarousel.pages.last?.body.contains("Change it any time") == true)
    }

    @Test func copyFollowsTheVoiceRules() {
        for page in WelcomeCarousel.pages {
            #expect(!page.title.contains("!") && !page.body.contains("!"))
        }
    }
}
