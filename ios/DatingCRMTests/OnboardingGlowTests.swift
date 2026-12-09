import Testing
@testable import DatingCRM

// The onboarding glow moves on every tap or page turn, so no two poses in a row may be the same, and it keeps cycling.
struct OnboardingGlowTests {
    @Test func carouselGlowChangesOnEveryTurn() {
        for step in 0..<8 {
            #expect(CarouselGlow.pose(step) != CarouselGlow.pose(step + 1))
        }
        #expect(CarouselGlow.pose(0) == CarouselGlow.pose(CarouselGlow.poses.count))
    }

    @Test func carouselGlowPosesAreWholeMeshRows() {
        for pose in CarouselGlow.poses {
            #expect(pose.points.count == 4 && pose.colors.count == 6)
        }
    }

    @Test func setupGlowChangesOnEveryTap() {
        for step in 0..<8 {
            #expect(SetupGlow.pose(step) != SetupGlow.pose(step + 1))
        }
        #expect(SetupGlow.pose(0) == SetupGlow.poses[0])
    }
}
