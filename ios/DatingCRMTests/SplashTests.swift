import Testing
@testable import DatingCRM

// The splash hands over to Today once the whole animation has played and held, and Today is ready, and never after 1.48 s.
struct SplashTests {
    @Test func todayReadyEarlyWaitsForTheWholeAnimation() {
        #expect(Splash.wait(ready: true, reduced: false, elapsed: .milliseconds(300)) == .milliseconds(1180))
    }

    @Test func todayReadyWhileTheWordmarkRisesWaitsForItToFinish() {
        // The dot has landed (920 ms) but the wordmark rises until 1080 ms, then holds 400 ms.
        #expect(Splash.wait(ready: true, reduced: false, elapsed: .milliseconds(920)) == .milliseconds(560))
        #expect(Splash.wait(ready: true, reduced: false, elapsed: .milliseconds(1080)) == .milliseconds(400))
    }

    @Test func todayReadyAfterTheAnimationCutsAtOnce() {
        #expect(Splash.wait(ready: true, reduced: false, elapsed: .milliseconds(1500)) == .zero)
    }

    @Test func aSlowLoadNeverHoldsTheSplashPastTheAnimation() {
        #expect(Splash.wait(ready: false, reduced: false, elapsed: .zero) == .milliseconds(1480))
        #expect(Splash.wait(ready: false, reduced: false, elapsed: .milliseconds(1400)) == .milliseconds(80))
        #expect(Splash.wait(ready: false, reduced: false, elapsed: .milliseconds(1600)) == .zero)
    }

    @Test func withMotionReducedTheFinishedMarkHoldsBrieflyThenGoes() {
        // Leaving at once (signed out, or Today already loaded) read as a flicker.
        #expect(Splash.wait(ready: true, reduced: true, elapsed: .zero) == .milliseconds(600))
        #expect(Splash.wait(ready: true, reduced: true, elapsed: .milliseconds(700)) == .zero)
        #expect(Splash.wait(ready: false, reduced: true, elapsed: .milliseconds(200)) == .milliseconds(1280))
    }
}
