import Foundation
import Testing
@testable import DatingCRM

/// Tinder synced on the phone: what tinder.com's page posts, and what the app uploads to the server.
struct TinderPhoneSyncTests {
    let server = StubServer()

    @Test func readsWhatThePagePosts() {
        #expect(TinderPageScript.Event(["type": "ready"]) == .ready)
        #expect(TinderPageScript.Event(["type": "matches", "items": [["has_messages": true, "match": ["_id": "m1"]]]])
            == .matches([["has_messages": true]]))
        #expect(TinderPageScript.Event(["type": "messages", "id": "m1", "items": [["_id": "a"], ["_id": "b"]]])
            == .messages(id: "m1", items: [[:], [:]]))
        #expect(TinderPageScript.Event(["type": "stopped", "status": 401, "what": "matches"]) == .stopped(status: 401, what: "matches"))
        #expect(TinderPageScript.Event(["type": "stopped", "status": NSNull(), "what": "messages"]) == .stopped(status: nil, what: "messages"))
    }

    @Test func ignoresAnythingElse() {
        #expect(TinderPageScript.Event(["type": "token", "token": "secret"]) == nil)
        #expect(TinderPageScript.Event(["type": "matches"]) == nil)
        #expect(TinderPageScript.Event("ready") == nil)
        #expect(TinderPageScript.Event(42) == nil)
    }

    @Test func thePageReadsThroughTinderWebsOwnHeadersAtAPersonsPace() {
        let source = TinderPageScript.source
        #expect(source.contains("messageHandlers.goodhourTinder"))
        #expect(source.contains("x-auth-token"))
        #expect(source.contains("/v2/matches?message=0"))
        #expect(source.contains("/v2/matches?message=1"))
        #expect(source.contains("wait(2, 5)"))
        // The session token is never posted to the app.
        #expect(!source.contains("token: "))
        #expect(!source.contains("TinderWeb/APIToken"))
    }

    @Test func tellsTheServerTinderSyncsOnThePhone() async throws {
        server.respond("", status: 204)

        try await server.client().syncTinderOnPhone()

        let request = try #require(server.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://crm.test/connectors/tinder/on-phone")
        #expect(request.httpBody == nil)
    }

    @Test func uploadsTheMatchesAndReadsWhichChatsToOpen() async throws {
        server.respond(#"{"read": [{"id": "m1", "them": "p1"}]}"#)
        let body = try JSONSerialization.data(withJSONObject: ["matches": [["has_messages": true, "match": ["_id": "m1"]]]])

        let unread = try await server.client().uploadTinderMatches(body)

        #expect(unread == [TinderUnreadChat(id: "m1", them: "p1")])
        let request = try #require(server.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://crm.test/connectors/tinder/phone-sync/matches")
        #expect(request.httpBody == body)
    }

    @Test func reportsWhyTinderStoppedThePhone() async throws {
        server.respond("", status: 204)

        try await server.client().reportTinderStopped(status: 401, what: "matches")

        let request = try #require(server.requests.first)
        #expect(request.url?.absoluteString == "https://crm.test/connectors/tinder/phone-sync/stopped")
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
        #expect(body?["status"] as? Int == 401)
        #expect(body?["what"] as? String == "matches")
    }

    @Test func readsWhetherAnAppSyncsOnThePhone() async throws {
        server.respond(#"[{"app": "tinder", "state": "connected", "alert": null, "on_phone": true}, {"app": "hinge", "state": "connected", "alert": null}]"#)

        let apps = try await server.client().connectedApps()

        #expect(apps.map(\.onPhone) == [true, nil])
    }
}
