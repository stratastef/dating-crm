import Testing
@testable import DatingCRM

// Today's greeting: the time of day, then a line about today or from the pool, never the last launch's line.
struct GreetingTests {
    @Test func theOpenerFollowsTheTimeOfDay() {
        #expect(Greeting.opener(Greeting.part(hour: 5)) == "Early start")
        #expect(Greeting.opener(Greeting.part(hour: 7)) == "Good morning")
        #expect(Greeting.opener(Greeting.part(hour: 13)) == "Good afternoon")
        #expect(Greeting.opener(Greeting.part(hour: 19)) == "Good evening")
        #expect(Greeting.opener(Greeting.part(hour: 23)) == "Hello, night owl")
        #expect(Greeting.opener(Greeting.part(hour: 3)) == "Hello, night owl")
    }

    @Test func aDateTodayIsWhatTheLineIsAbout() {
        let lines = Greeting.lines(part: .evening, datesToday: 1, waiting: 4)
        #expect(lines.allSatisfy { $0.contains("date today") })
    }

    @Test func neverTheLastLaunchsLine() {
        var random = SystemRandomNumberGenerator()
        let lines = Greeting.lines(part: .morning, datesToday: 0, waiting: 2)
        for last in lines {
            for _ in 0..<20 {
                #expect(Greeting.pick(hour: 8, datesToday: 0, waiting: 2, last: last, using: &random).line != last)
            }
        }
    }

    @Test func everyPartOfTheDayHasAPoolOfAtLeastEight() {
        for part in Greeting.Part.allCases {
            #expect(Greeting.pool(part).count >= 8)
            #expect(Set(Greeting.pool(part)).count == Greeting.pool(part).count)
        }
    }

    @Test func noExclamationMarksOrEmoji() {
        for part in Greeting.Part.allCases {
            for line in Greeting.lines(part: part, datesToday: 0, waiting: 3) + [Greeting.opener(part)] {
                #expect(!line.contains("!"))
                #expect(line.unicodeScalars.allSatisfy { $0.isASCII || $0 == "’" })
            }
        }
    }
}
