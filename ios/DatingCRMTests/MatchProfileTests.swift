import Foundation
import Testing
@testable import DatingCRM

/// The match's full profile, the draft rewrites behind the chat's long press, and the match's persona.
struct MatchProfileTests {
    let server = StubServer()

    @Test func readsTheMatchProfileAndEveryPhotoOfACard() async throws {
        server.respond("""
        {"id": 1, "app": "tinder", "name": "Maya", "stage": "chatting", "notes": "", "stalled": false, "hot": false,
         "lead_photo_url": "https://img.test/1.jpg",
         "photos": ["https://img.test/1.jpg", "https://img.test/2.jpg"],
         "profile": {"bio": "Chili crisp on everything.", "age": 29, "distance_mi": 3, "job": "Designer at Acme",
                     "school": null, "city": "Brooklyn", "facts": ["Dog person"],
                     "prompts": [{"question": "My most irrational fear", "answer": "Running out of chili crisp"}]}}
        """)

        let card = try await server.client().card(id: 1)

        #expect(card.photos?.map(\.absoluteString) == ["https://img.test/1.jpg", "https://img.test/2.jpg"])
        let person = MatchProfileView.Person(card: card)
        #expect(person.nameAndAge == "Maya, 29")
        #expect(person.bio == "Chili crisp on everything.")
        #expect(person.prompts == [.init(question: "My most irrational fear", answer: "Running out of chili crisp")])
        #expect(person.facts == ["Brooklyn", "Dog person"])
        #expect(person.subtitle.contains("Designer at Acme") && person.subtitle.hasSuffix("Tinder"))
        #expect(person.cardID == 1)
    }

    @Test func aCardFromAnOlderServerShowsItsLeadPhotoAndNoProfile() async throws {
        server.respond("""
        {"id": 2, "app": "hinge", "name": "Bea", "stage": "matched", "notes": "", "stalled": false, "hot": false,
         "lead_photo_url": "https://img.test/b.jpg"}
        """)

        let person = MatchProfileView.Person(card: try await server.client().card(id: 2))

        #expect(person.photos.map(\.absoluteString) == ["https://img.test/b.jpg"])
        #expect(person.bio.isEmpty && person.prompts.isEmpty && person.facts.isEmpty)
        #expect(person.nameAndAge == "Bea")
    }

    @Test func aSwipeCandidateShowsItsJobFactsAndPrompts() async throws {
        server.respond("""
        [{"id": 7, "app": "hinge", "name": "Ava", "bio": "Bookstore regular.", "photos": ["https://img.test/a.jpg"],
          "age": 29, "distance_mi": 3, "suggestion": "like", "reason": "Reads.", "source": "model", "decision": null,
          "paid_item": null,
          "profile": {"bio": "Bookstore regular.", "age": 29, "distance_mi": 3, "job": "Bookseller", "school": null,
                      "city": "Park Slope", "facts": ["Cat person"],
                      "prompts": [{"question": "My simple pleasures", "answer": "A window seat"}]}}]
        """)

        let candidate = try #require(try await server.client().swipes().first)
        let person = MatchProfileView.Person(candidate: candidate)

        #expect(person.prompts == [.init(question: "My simple pleasures", answer: "A window seat")])
        #expect(person.facts == ["Park Slope", "Cat person"])
        #expect(person.subtitle.contains("Bookseller") && person.subtitle.hasSuffix("Hinge"))
    }

    @Test func aToneChipAsksForOneRewriteThatReplacesTheDraft() async throws {
        server.respond("""
        [{"id": 10, "card_id": 1, "kind": "reply", "status": "pending", "original": "7:30, thai basil?", "edited": null,
          "guardrail": [], "hot_lead": false, "sendable": true, "persona": "witty"}]
        """, status: 201)

        let drafts = try await server.client().rewrite(draftID: 9, tone: "shorter", replace: true)

        #expect(drafts.map(\.original) == ["7:30, thai basil?"])
        #expect(drafts.first?.persona == "witty")
        let request = try #require(server.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://crm.test/drafts/9/rewrite")
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? NSDictionary
        #expect(body == ["tone": "shorter", "count": 1, "replace": true])
    }

    @Test func writeAnotherAsksForTakesWithoutATone() async throws {
        server.respond("[]", status: 201)

        _ = try await server.client().rewrite(draftID: 9, count: 2)

        let body = try JSONSerialization.jsonObject(with: try #require(server.requests.first?.httpBody)) as? NSDictionary
        #expect(body == ["count": 2, "replace": false])
    }

    @Test func readsThePersonaAndHandsItBackToAutomatic() async throws {
        server.respond("""
        {"persona": "playful", "chosen_by": "engine", "reason": "she jokes a lot", "suggested": null,
         "suggested_reason": null, "options": [{"name": "playful", "description": "Light and teasing"}]}
        """)
        server.respond("""
        {"persona": "playful", "chosen_by": "engine", "reason": null, "suggested": null, "suggested_reason": null,
         "options": []}
        """)
        let client = server.client()

        let persona = try #require(try await client.persona(cardID: 1))
        _ = try await client.setPersona(cardID: 1, name: nil)

        #expect(persona.automatic && persona.persona == "playful" && persona.options.map(\.name) == ["playful"])
        let put = server.requests[1]
        #expect(put.httpMethod == "PUT")
        #expect(put.url?.absoluteString == "https://crm.test/cards/1/persona")
        #expect(String(decoding: try #require(put.httpBody), as: UTF8.self) == #"{"persona":null}"#)
    }

    @Test func aServerWithoutPersonasHidesThePicker() async throws {
        server.respond(#"{"detail": "Not Found"}"#, status: 404)

        #expect(try await server.client().persona(cardID: 1) == nil)
    }
}
