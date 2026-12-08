import Foundation
import Testing
@testable import DatingCRM

struct SetupFlowTests {
    private func steps(done: [SetupStep.Step] = []) -> [SetupStep] {
        SetupStep.Step.flowOrder.map { SetupStep(step: $0, done: done.contains($0)) }
    }

    @Test func firstRunShowsEveryPageAboutTheUserFirst() {
        let pages = SetupPage.pages(
            steps: steps(done: [.calendar]), firstRun: true, pastChatsAvailable: true, hasPastChats: false)

        #expect(pages == [.preferences, .pastChats, .voice, .autonomy, .swipeLayout, .datingApps, .calendar, .done])
    }

    @Test func finishSetupShowsOnlyWhatIsLeft() {
        let pages = SetupPage.pages(
            steps: steps(done: [.preferences, .voice, .swipeLayoutAndAutonomy]), firstRun: false,
            pastChatsAvailable: true, hasPastChats: true)

        #expect(pages == [.datingApps, .calendar, .done])
    }

    @Test func pastChatsPageNeedsAServerThatHasThem() {
        let pages = SetupPage.pages(steps: steps(), firstRun: true, pastChatsAvailable: false, hasPastChats: false)

        #expect(!pages.contains(.pastChats))
    }

    @Test func aTappedRowOpensOnItsPage() {
        let pages = SetupPage.pages(
            steps: steps(done: [.preferences]), firstRun: false, pastChatsAvailable: true, hasPastChats: true,
            start: .datingApps)

        #expect(pages == [.datingApps, .calendar, .done])
    }

    @Test func autonomyAndSwipeLayoutBothCompleteOneServerStep() {
        #expect(SetupPage.autonomy.step == .swipeLayoutAndAutonomy)
        #expect(SetupPage.swipeLayout.step == .swipeLayoutAndAutonomy)
        #expect(SetupPage.pastChats.step == nil)
    }

    @MainActor @Test func lookingForLeadsTheWishesAndKeepsTheUsersWords() {
        let model = SetupModel(client: StubServer().client())
        model.preferences.wishes = "Someone who likes hiking."

        model.chooseLookingFor("I'm looking for a relationship.")
        #expect(model.preferences.wishes == "I'm looking for a relationship. Someone who likes hiking.")
        #expect(model.ownWords == "Someone who likes hiking.")

        model.chooseLookingFor("I'm looking for something casual.")
        #expect(model.preferences.wishes == "I'm looking for something casual. Someone who likes hiking.")
    }
}

struct PastChatTests {
    let server = StubServer()

    private let chat = """
    {"id": 7, "app": "hinge", "name": "Jess", "outcome": "date", "outcome_evidence": "See you Thursday at 8",
     "outcome_by": "engine", "persona": "playful", "messages": 48, "card_id": 12}
    """

    @Test func readsPastChatsWithClaudesGuess() async throws {
        server.respond("[\(chat)]")

        let chats = try await server.client().pastChats()

        #expect(chats.first?.outcome == .date)
        #expect(chats.first?.outcomeEvidence == "See you Thursday at 8")
        #expect(chats.first?.confirmed == false)
        #expect(chats.first?.cardId == 12)
        #expect(server.requests.first?.url?.absoluteString == "https://crm.test/past-chats")
    }

    @Test func importsEveryChatFromAConnectedApp() async throws {
        server.respond("[\(chat)]", status: 201)

        _ = try await server.client().importPastChats(fromApp: "tinder")

        let request = try #require(server.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://crm.test/past-chats/from-cards")
        let body = try #require(request.httpBody)
        #expect(try JSONSerialization.jsonObject(with: body) as? NSDictionary == ["all": true, "app": "tinder"] as NSDictionary)
    }

    @Test func addsAScreenshotToTheSameChat() async throws {
        server.respond(chat, status: 201)

        _ = try await server.client().importPastChat(screenshot: Data([0xFF, 0xD8]), addingTo: 7)

        let request = try #require(server.requests.first)
        #expect(request.url?.absoluteString == "https://crm.test/past-chats/screenshots?past_chat_id=7")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/jpeg")
    }

    @Test func confirmsAnOutcomeAsTheUsers() async throws {
        server.respond(chat.replacingOccurrences(of: "\"engine\"", with: "\"user\""))

        let confirmed = try await server.client().setOutcome(.date, pastChatID: 7)

        #expect(confirmed.confirmed)
        let request = try #require(server.requests.first)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.absoluteString == "https://crm.test/past-chats/7")
        let body = try #require(request.httpBody)
        #expect(try JSONSerialization.jsonObject(with: body) as? NSDictionary == ["outcome": "date"] as NSDictionary)
    }

    @Test func clearsAnOutcomeWithAnExplicitNull() async throws {
        server.respond(chat)

        _ = try await server.client().setOutcome(nil, pastChatID: 7)

        let body = try #require(server.requests.first?.httpBody)
        #expect(String(decoding: body, as: UTF8.self) == #"{"outcome":null}"#)
    }
}
