import Foundation

/// What the top of a card's Details page shows (the Next up card), from the card alone. One at a time, in order:
/// the date to rate, the plan, the rated date, where the chat stands, else nothing.
enum NextUp: Equatable {
    /// How the date went: Dated, or Date set with its due day passed. Unrated first; once rated, until a new plan.
    case rate
    /// The next action as the plan: its day and time, Add to Calendar and Done.
    case plan
    /// Where the chat stands: the last message, whose turn, what autopilot plans.
    case chat
    /// Nothing to show: no plan, no date, no chat yet.
    case nothing

    static func of(_ card: Card, now: Date = .now, calendar: Calendar = .current) -> NextUp {
        let planned = !(card.nextAction ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        if card.dateRating == nil && (card.stage == .dated || dateHasPassed(card, now: now, calendar: calendar)) {
            return .rate
        }
        if planned { return .plan }
        if card.stage == .dated { return .rate }
        if card.stage != .archived
            && (card.lastMessage != nil || card.plannedSend != nil || card.scheduledSend != nil || card.handover != nil) {
            return .chat
        }
        return .nothing
    }

    /// A Date set card whose due day is before today: the date has happened, so the card asks how it went.
    static func dateHasPassed(_ card: Card, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard card.stage == .dateSet, let due = card.dueDate else { return false }
        return RelativeTime.daysFrom(now, to: due, calendar: calendar) < 0
    }
}

/// The day and time a next action names, read from its words on the phone ("Drinks Thursday 7pm at Proof"), with no
/// AI call. It fills an empty due day as the user types, and the plan's time chip.
enum PlanDate {
    struct Found: Equatable {
        /// The named moment; noon on the day when the words name no time.
        var date: Date
        /// The words name a time of day ("7pm", "19:30", "noon"), not only a day.
        var hasTime: Bool
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    /// The first date the words name, if any. Relative words ("Thursday", "tomorrow") count from today.
    static func find(in text: String) -> Found? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = detector?.firstMatch(in: text, range: range), let date = match.date,
              let words = Range(match.range, in: text) else { return nil }
        return Found(date: date, hasTime: namesATime(String(text[words])))
    }

    /// NSDataDetector gives noon for a day with no time, so whether the user named one is read from the words.
    static func namesATime(_ words: String) -> Bool {
        words.lowercased().range(
            of: #"\d\s*(am|pm|a\.m\.|p\.m\.)|\d:\d\d|\bnoon\b|\bmidnight\b"#, options: .regularExpression
        ) != nil
    }
}
