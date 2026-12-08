import SwiftUI

/// A warm greeting over Today's count, new on every launch, the way a new chat in Claude opens with a kind line. It
/// opens with the time of day, then one short line: about today when there is something worth saying (a date today,
/// nothing waiting), otherwise one from a pool for that time of day. Never the line the last launch showed. The voice
/// is the brand's (docs/brand/README.md): calm, short, no exclamation marks, no emoji, no guilt or urgency, and never
/// a claim about what autopilot did.
struct Greeting: Equatable {
    let opener: String
    let line: String

    /// This launch's greeting, picked on Today's first load and kept as long as the process.
    @MainActor static private(set) var current: Greeting?

    /// The greeting for this launch: picked the first time, then the same one for every later load.
    @MainActor static func forLaunch(today: Today, now: Date = .now) -> Greeting {
        if let current { return current }
        let defaults = UserDefaults.standard
        var random = SystemRandomNumberGenerator()
        let picked = pick(
            hour: Calendar.current.component(.hour, from: now),
            datesToday: today.today.filter { $0.kind == .date }.count,
            waiting: today.review.count,
            last: defaults.string(forKey: lastKey),
            using: &random)
        defaults.set(picked.line, forKey: lastKey)
        current = picked
        return picked
    }

    static let lastKey = "greeting.last"

    /// The five parts of the day, each with its own opener and pool.
    enum Part: Equatable, CaseIterable { case earlyMorning, morning, afternoon, evening, lateNight }

    static func part(hour: Int) -> Part {
        switch hour {
        case 4..<7: .earlyMorning
        case 7..<12: .morning
        case 12..<17: .afternoon
        case 17..<22: .evening
        default: .lateNight
        }
    }

    /// The opener for this moment, before a greeting is picked.
    static var openerNow: String { opener(part(hour: Calendar.current.component(.hour, from: .now))) }

    static func opener(_ part: Part) -> String {
        switch part {
        case .earlyMorning: "Early start"
        case .morning: "Good morning"
        case .afternoon: "Good afternoon"
        case .evening: "Good evening"
        case .lateNight: "Hello, night owl"
        }
    }

    /// The lines that fit now. About today first, when there is something to say, then the pool for the time of day.
    static func lines(part: Part, datesToday: Int, waiting: Int) -> [String] {
        var about: [String] = []
        if datesToday == 1 {
            about += [
                "You have a date today. Enjoy it.",
                "A date today. Go have a good time.",
                "A date today. Be yourself, that's the point.",
            ]
        }
        if datesToday > 1 {
            about += ["\(datesToday) dates today. Pace yourself.", "\(datesToday) dates today. Enjoy each one."]
        }
        if waiting == 0 && datesToday == 0 {
            about += [
                "Nothing waits on you. Enjoy the quiet.",
                "All caught up. The rest can wait.",
                "Nothing needs you right now. Nice.",
            ]
        }
        if !about.isEmpty { return about }
        return pool(part) + [
            "Fewer, better dates.",
            "Glad you're here.",
            "Good conversations take their time.",
        ]
    }

    /// The everyday lines for each part of the day: calm, short, no guilt, no urgency.
    static func pool(_ part: Part) -> [String] {
        switch part {
        case .earlyMorning: [
            "The day hasn't started yet. Neither have your matches.",
            "Quiet hours. Nothing here is in a hurry.",
            "Up early. Coffee first, replies later.",
            "A calm start beats a fast one.",
            "Ease in. The day will wait for you.",
            "Early light, clear head. Good time to think about who you like.",
            "Nothing's urgent before breakfast.",
            "Take a slow minute before the day takes over.",
        ]
        case .morning: [
            "Coffee first. Your matches can wait a minute.",
            "A fresh day for good conversations.",
            "Start easy. One good reply beats five quick ones.",
            "Here's what's on your plate today.",
            "New day, same rule: only the people worth it.",
            "A quick look, then on with your morning.",
            "Mornings are for clear heads and kind replies.",
            "Plenty of day left for the good ones.",
        ]
        case .afternoon: [
            "A quick look, then back to your day.",
            "Here's where things stand.",
            "Take a minute for the people worth it.",
            "Halfway through the day. Nothing's running away.",
            "A short break is a good time for a good reply.",
            "Check in, then get back to it.",
            "Afternoons are for low-key catch-ups.",
            "A few minutes here goes a long way.",
        ]
        case .evening: [
            "Evenings are for good conversations.",
            "A good hour to catch up.",
            "Wind down. Reply to the ones that matter.",
            "The day's done. Time for the people you like.",
            "Good evening for a good chat.",
            "Settle in. Nothing here needs rushing.",
            "Evenings suit thoughtful replies.",
            "Make plans, or just enjoy the night.",
        ]
        case .lateNight: [
            "Keep it short tonight. Sleep is a good look.",
            "Late replies can wait for morning.",
            "Rest well. Your matches will be here tomorrow.",
            "The best replies are written after a good sleep.",
            "Quick look, then lights out.",
            "Nothing here needs you tonight.",
            "Late night thoughts make better drafts than sends.",
            "Tomorrow's a better time to say it.",
        ]
        }
    }

    /// One greeting for these facts, never with the line `last`.
    static func pick(
        hour: Int, datesToday: Int, waiting: Int, last: String?, using random: inout some RandomNumberGenerator
    ) -> Greeting {
        let part = part(hour: hour)
        let all = lines(part: part, datesToday: datesToday, waiting: waiting)
        let fresh = all.filter { $0 != last }
        let line = (fresh.isEmpty ? all : fresh).randomElement(using: &random) ?? "Glad you're here."
        return Greeting(opener: opener(part), line: line)
    }
}

/// Today's header: the greeting's opener large in New York, its line under it once picked. Both are in `.primary`:
/// the header sits on the strongest part of the color field, where the grey `.secondaryText` falls to about 2:1, while
/// the label color stays above 4.5:1 in light and dark. The line is told apart by size and weight instead.
struct GreetingRow: View {
    let opener: String
    let line: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(opener)
                .font(.pageTitle)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            Text(line ?? " ")
                .font(.lede)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(line == nil ? 0 : 1)  // holds its place, so nothing jumps when the line comes in
                .animation(.easeInOut(duration: 0.4), value: line)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Space.s)
        .padding(.bottom, Space.s)  // the list adds the rest: about 52 pt to the count, as between the other blocks
        .accessibilityElement(children: .combine)
    }
}
