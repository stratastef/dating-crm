import Testing
@testable import DatingCRM

// Today's count rolls up from 0 as the app opens: every number up to 12, then 12 even steps, always ending on the count.
struct CountUpTests {
    @Test func nothingWaitingRollsNothing() {
        #expect(CountUp.steps(to: 0).isEmpty)
    }

    @Test func aSmallCountShowsEveryNumber() {
        #expect(CountUp.steps(to: 1) == [1])
        #expect(CountUp.steps(to: 5) == [1, 2, 3, 4, 5])
        #expect(CountUp.steps(to: 12) == Array(1...12))
    }

    @Test func aLargeCountTakesTwelveEvenStepsEndingOnIt() {
        let steps = CountUp.steps(to: 40)
        #expect(steps.count == 12)
        #expect(steps.last == 40)
        #expect(steps == steps.sorted())
        #expect(Set(steps).count == 12)
    }
}
