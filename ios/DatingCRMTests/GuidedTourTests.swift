import Foundation
import Testing
@testable import DatingCRM

// The tour opens with a welcome on Today, then names every tab once, in the tab bar's order, and ends after the last.
struct GuidedTourTests {
    @Test func welcomeOnTodayThenEachTabInOrder() {
        let tabs = GuidedTour.steps.map(\.tab)
        #expect(tabs == [.today, .today, .review, .pipeline, .swipe, .you])
    }

    @Test func nextStopsAfterTheLastStep() {
        #expect(GuidedTour.next(after: 0) == 1)
        #expect(GuidedTour.next(after: GuidedTour.steps.count - 2) == GuidedTour.steps.count - 1)
        #expect(GuidedTour.next(after: GuidedTour.steps.count - 1) == nil)
    }

    @Test func aStepOnAnotherTabWaitsForThatTabToBeTapped() {
        #expect(GuidedTour.waitsForTap(step: 1, showing: .today) == false)
        #expect(GuidedTour.waitsForTap(step: 2, showing: .today) == true)
        #expect(GuidedTour.waitsForTap(step: 2, showing: .review) == false)
    }

    @Test func onlyTheWelcomeHasNoSpotlight() {
        #expect(GuidedTour.steps.map(\.spotlit) == [false, true, true, true, true, true])
    }

    @Test func everyTabStepAsksForItsTap() {
        for step in GuidedTour.steps.dropFirst(2) {
            #expect(step.prompt.contains("Tap \(step.title)"))
        }
    }

    @Test func theFiveTabsShareTheFloatingBarEvenly() {
        let size = CGSize(width: 440, height: 956)
        let today = GuidedTour.tabItemFrame(.today, in: size)
        let you = GuidedTour.tabItemFrame(.you, in: size)
        #expect(abs(today.midX - (29 + 382.0 / 10)) < 0.5)
        #expect(abs(you.midX - (440 - 29 - 382.0 / 10)) < 0.5)
        #expect(abs(today.maxY - (956 - 21 - 2)) < 0.5)
    }

    @Test func copyFollowsTheVoiceRules() {
        for step in GuidedTour.steps {
            #expect(!step.body.contains("!"))
            #expect(!step.title.contains("!"))
        }
    }
}
