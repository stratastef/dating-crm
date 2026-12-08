import Testing
@testable import DatingCRM

// The splash hands over to Today once the whole animation has played and held, and Today is ready, and never after 2.08 s.
struct SplashTests {
    @Test func todayReadyEarlyWaitsForTheWholeAnimation() {
        #expect(Splash.wait(ready: true, reduced: false, elapsed: .milliseconds(300)) == .milliseconds(1780))
    }

    @Test func todayReadyWhileTheWordmarkRisesWaitsForItToFinish() {
        // The dot has landed (920 ms) but the wordmark rises until 1080 ms, then holds 1 s.
        #expect(Splash.wait(ready: true, reduced: false, elapsed: .milliseconds(920)) == .milliseconds(1160))
        #expect(Splash.wait(ready: true, reduced: false, elapsed: .milliseconds(1080)) == .milliseconds(1000))
    }

    @Test func todayReadyAfterTheAnimationCutsAtOnce() {
        #expect(Splash.wait(ready: true, reduced: false, elapsed: .milliseconds(2100)) == .zero)
    }

    @Test func aSlowLoadNeverHoldsTheSplashPastTheAnimation() {
        #expect(Splash.wait(ready: false, reduced: false, elapsed: .zero) == .milliseconds(2080))
        #expect(Splash.wait(ready: false, reduced: false, elapsed: .milliseconds(2000)) == .milliseconds(80))
        #expect(Splash.wait(ready: false, reduced: false, elapsed: .milliseconds(2200)) == .zero)
    }

    @Test func withMotionReducedTheFinishedMarkHoldsBrieflyThenGoes() {
        // Leaving at once (signed out, or Today already loaded) read as a flicker.
        #expect(Splash.wait(ready: true, reduced: true, elapsed: .zero) == .milliseconds(600))
        #expect(Splash.wait(ready: true, reduced: true, elapsed: .milliseconds(700)) == .zero)
        #expect(Splash.wait(ready: false, reduced: true, elapsed: .milliseconds(200)) == .milliseconds(1880))
    }
}
