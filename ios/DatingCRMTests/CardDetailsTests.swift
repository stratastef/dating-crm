import Foundation
import Testing
@testable import DatingCRM

/// The Details page's Next up card, the plan's day read from its words, the stage track's days and the offers' drafts.
struct CardDetailsTests {
    let server = StubServer()

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Edmonton")!
        return calendar
    }

    /// Tuesday 8 December 2026, 22:00 in Edmonton.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 22))! }

    func date(_ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day))! }

    func card(_ stage: Stage, plan: String? = nil, due: Date? = nil, rating: Int? = nil) -> Card {
        Card(id: 1, app: "tinder", name: "Sam", stage: stage, notes: "", nextAction: plan, dueDate: due, dateRating: rating)
    }

    @Test func aPlanLeadsTheCardUntilItsDayHasPassedThenTheCardAsksHowItWent() {
        let next = { NextUp.of($0, now: now, calendar: calendar) }
        #expect(next(card(.dateSet, plan: "Drinks Thursday 7pm at Proof", due: date(10))) == .plan)
        #expect(next(card(.dateSet, plan: "Drinks Thursday 7pm at Proof", due: date(8))) == .plan)  // tonight
        #expect(next(card(.dateSet, plan: "Drinks Thursday 7pm at Proof", due: date(7))) == .rate)
        // Rated, the plan for the next date leads again; with no plan the rated date stays on top.
        #expect(next(card(.dated, plan: "Second date Saturday", rating: 4)) == .plan)
        #expect(next(card(.dated, rating: 4)) == .rate)
        #expect(next(card(.dated, plan: "Second date Saturday")) == .rate)
    }

    @Test func withNoPlanTheCardShowsWhereTheChatStandsOrNothing() {
        var chatting = card(.chatting)
        #expect(NextUp.of(chatting, now: now, calendar: calendar) == .nothing)
        chatting.lastMessage = LastMessage(sender: .them, body: "which pizza place is best", sentAt: now)
        #expect(NextUp.of(chatting, now: now, calendar: calendar) == .chat)
        chatting.stage = .archived
        #expect(NextUp.of(chatting, now: now, calendar: calendar) == .nothing)
        // Whitespace is no plan.
        #expect(NextUp.of(card(.chatting, plan: "  "), now: now, calendar: calendar) == .nothing)
    }

    @Test func thePlansDayAndTimeAreReadFromItsWords() throws {
        let found = try #require(PlanDate.find(in: "Drinks December 11, 2026 at 7pm at Proof"))
        let parts = Calendar.current.dateComponents([.month, .day, .hour], from: found.date)
        #expect(parts.month == 12 && parts.day == 11 && parts.hour == 19)
        #expect(found.hasTime)
        #expect(PlanDate.find(in: "Call her back") == nil)
        #expect(PlanDate.namesATime("thursday 7pm") && PlanDate.namesATime("Fri 19:30") && PlanDate.namesATime("noon sat"))
        #expect(!PlanDate.namesATime("Thursday") && !PlanDate.namesATime("Dec 11"))
    }

    @Test func theStageTrackReadsTheDayOfEachStepWhicheverWayItsKeyIsSpelled() async throws {
        server.respond("""
        {"id": 1, "app": "tinder", "name": "Sam", "stage": "date_set", "notes": "", "stalled": false, "hot": false,
         "stage_dates": {"matched": "2026-11-28T10:00:00Z", "date_set": "2026-12-07T18:00:00Z"}}
        """)

        let sam = try await server.client().card(id: 1)

        #expect(sam.reached(.matched) == Date(timeIntervalSince1970: 1_795_860_000))
        #expect(sam.reached(.dateSet) == Date(timeIntervalSince1970: 1_796_666_400))
        #expect(sam.reached(.chatting) == nil)
    }

    @Test func anOffersDraftNamesItsAimAndAPlainDraftSendsNoBody() async throws {
        let draft = #"{"id": 5, "card_id": 1, "kind": "reply", "status": "pending", "original": "see you at 7!", "edited": null, "guardrail": [], "hot_lead": false, "sendable": true}"#
        server.respond(draft)
        server.respond(draft)

        _ = try await server.client().writeDraft(cardID: 1, aim: .confirmDate)
        _ = try await server.client().writeDraft(cardID: 1)

        let body = try #require(server.requests[0].httpBody)
        #expect(try JSONDecoder().decode([String: String].self, from: body) == ["aim": "confirm_date"])
        #expect(server.requests[0].url?.absoluteString == "https://crm.test/cards/1/drafts")
        #expect(server.requests[1].httpBody == nil)
    }
}
