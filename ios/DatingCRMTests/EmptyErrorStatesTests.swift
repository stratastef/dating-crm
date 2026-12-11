import Foundation
import Testing
@testable import DatingCRM

struct EmptyErrorStatesTests {
    let server = StubServer()

    // Errors read as plain words: never a status code or the system's text.

    @Test func serverAnswersAreInPlainWords() {
        #expect(APIError(status: 401).friendly == FriendlyError.signedOut)
        #expect(APIError(status: 404).friendly == FriendlyError.gone)
        #expect(APIError(status: 409).friendly == FriendlyError.changed)
        #expect(APIError(status: 429).friendly == FriendlyError.tooMany)
        #expect(APIError(status: 502).friendly == FriendlyError.serverTrouble)
        #expect(APIError(status: 418).friendly == FriendlyError.other)
        #expect(!APIError(status: 500).friendly.contains("500"))
    }

    @Test func connectionErrorsSayOfflineOrNoAnswer() {
        #expect(URLError(.notConnectedToInternet).friendly == FriendlyError.offline)
        #expect(URLError(.networkConnectionLost).friendly == FriendlyError.offline)
        #expect(URLError(.timedOut).friendly == FriendlyError.noAnswer)
        #expect(URLError(.cannotFindHost).friendly == FriendlyError.noAnswer)
        #expect(FriendlyError.isOffline(URLError(.notConnectedToInternet)))
        #expect(FriendlyError.isOffline(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
        #expect(!FriendlyError.isOffline(URLError(.timedOut)))
        #expect(!FriendlyError.isOffline(APIError(status: 500)))
    }

    @Test func anAnswerTheAppCannotReadSaysUpdateTheApp() {
        let error = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "no"))
        #expect(error.friendly == FriendlyError.unreadable)
    }

    // Offline is said once, on the status strip; the screens keep what they showed.

    @Test func theStripSaysSinceWhenThePhoneIsOfflineAndCountsReturns() {
        let connectivity = Connectivity(monitoring: false)
        let since = Date(timeIntervalSince1970: 1_800_000_000)
        connectivity.update(online: true)
        #expect(!connectivity.isOffline)
        #expect(connectivity.reconnects == 0)

        connectivity.update(online: false, now: since)
        connectivity.update(online: false, now: since.addingTimeInterval(60))  // still since the first
        #expect(connectivity.offlineSince == since)
        #expect(Connectivity.text(since: since).hasPrefix("Offline · as of "))

        connectivity.update(online: true)
        #expect(!connectivity.isOffline)
        #expect(connectivity.reconnects == 1)
    }

    @Test func goingOfflineKeepsTheQueueThatShowsWithoutAnError() async throws {
        server.respond("""
        [{"kind": "handover", "hot": false, "card_id": 2, "card_name": "Kim", "draft": null}]
        """)
        let defaults = try #require(UserDefaults(suiteName: "EmptyErrorStatesTests.offline"))
        let line = Line(server: server)
        let review = ReviewQueue(client: line.client(), defaults: defaults)
        await review.load()
        let shown = review.items
        #expect(shown.count == 1)

        line.offline = true
        await review.load()
        #expect(review.items == shown)
        #expect(review.error == nil)

        // Nothing showed yet: the error replaces the skeleton.
        let fresh = ReviewQueue(client: line.client(), defaults: defaults)
        await fresh.load()
        #expect(fresh.error == FriendlyError.offline)
    }

    // Review's "All caught up" counts what the user cleared today.

    @Test func clearingCountsForTodayAndUndoTakesItBack() async throws {
        let defaults = try #require(UserDefaults(suiteName: "EmptyErrorStatesTests.cleared"))
        defaults.removePersistentDomain(forName: "EmptyErrorStatesTests.cleared")
        server.respond("""
        [{"kind": "draft", "hot": false, "card_id": 1, "card_name": "Ada",
          "draft": {"id": 5, "card_id": 1, "kind": "reply", "status": "pending", "original": "hi", "edited": null, "sendable": false}},
         {"kind": "handover", "hot": false, "card_id": 2, "card_name": "Kim", "draft": null}]
        """)
        let review = ReviewQueue(client: server.client(), undoWindow: .seconds(60), defaults: defaults)
        await review.load()
        #expect(review.clearedToday == 0)

        let ada = review.items[0]
        review.dismiss(ada)
        #expect(review.clearedToday == 1)
        review.undo(ada)
        #expect(review.clearedToday == 0)
        review.remove(review.items[0])
        review.remove(review.items[0])
        #expect(review.clearedToday == 2)
        #expect(ReviewQueue.clearedCount(defaults) == 2)
        #expect(ReviewQueue.clearedCount(defaults, now: .now.addingTimeInterval(2 * 86_400)) == 0)
    }

    @Test func caughtUpSaysWhatWasClearedAndWhoIsWritingBack() {
        #expect(CaughtUp.message(clearedToday: 0) == "Goodhour drafts the next replies as they come in.")
        #expect(CaughtUp.message(clearedToday: 7) == "You cleared 7 today. Goodhour drafts the next replies as they come in.")
        #expect(CaughtUp.writingBack(1) == "1 match is writing back")
        #expect(CaughtUp.writingBack(3) == "3 matches are writing back")
    }
}

/// The stub server behind a connection that can drop: offline, every request fails as iOS fails it.
private final class Line {
    let server: StubServer
    var offline = false

    init(server: StubServer) { self.server = server }

    func client() -> APIClient {
        let stub = server.transport
        return APIClient(baseURL: URL(string: "https://crm.test")!, token: "secret") { request in
            if await self.offline { throw URLError(.notConnectedToInternet) }
            return try await stub(request)
        }
    }
}
