import Foundation
import Testing
@testable import DatingCRM

/// In-app Tinder sign-in: what the page script posts becomes the session token (and headers) the server stores.
struct TinderSignInTests {
    private let token = "0d6b6c3e-1f2a-4b5c-8d9e-0f1a2b3c4d5e"

    @Test func takesTheTokenAndTheOtherHeaders() {
        let found = TinderTokenScript.parse([
            "token": token,
            "headers": ["persistent-device-id": "dev-1", "platform": "web", "x-auth-token": token],
        ])

        #expect(found == .init(token: token, headers: ["persistent-device-id": "dev-1", "platform": "web"]))
    }

    @Test func dropsTheQuotesLocalStorageKeepsAroundIt() {
        #expect(TinderTokenScript.parse(["token": "\"\(token)\"\n"])?.token == token)
    }

    @Test func ignoresAnythingThatIsNotAToken() {
        #expect(TinderTokenScript.parse(["token": "null"]) == nil)
        #expect(TinderTokenScript.parse(["token": ""]) == nil)
        #expect(TinderTokenScript.parse(["token": "not a token at all, just text"]) == nil)
        #expect(TinderTokenScript.parse(token) == nil)
        #expect(TinderTokenScript.parse(42) == nil)
    }

    @Test func theScriptWatchesTheHeaderAndLocalStorageAndOpensLogIn() {
        #expect(TinderTokenScript.source.contains("x-auth-token"))
        #expect(TinderTokenScript.source.contains("TinderWeb/APIToken"))
        #expect(TinderTokenScript.source.contains("messageHandlers.goodhourToken"))
        #expect(TinderTokenScript.source.contains("'log in'"))
    }
}
