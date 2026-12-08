import Foundation
import Testing
@testable import DatingCRM

/// In-app Tinder sign-in: what the page script posts becomes the session token the server stores.
struct TinderSignInTests {
    @Test func takesTheHeaderValueAsIs() {
        #expect(TinderTokenScript.clean("0d6b6c3e-1f2a-4b5c-8d9e-0f1a2b3c4d5e") == "0d6b6c3e-1f2a-4b5c-8d9e-0f1a2b3c4d5e")
    }

    @Test func dropsTheQuotesLocalStorageKeepsAroundIt() {
        #expect(TinderTokenScript.clean("\"0d6b6c3e-1f2a-4b5c-8d9e-0f1a2b3c4d5e\"\n") == "0d6b6c3e-1f2a-4b5c-8d9e-0f1a2b3c4d5e")
    }

    @Test func ignoresAnythingThatIsNotAToken() {
        #expect(TinderTokenScript.clean("null") == nil)
        #expect(TinderTokenScript.clean("") == nil)
        #expect(TinderTokenScript.clean("not a token at all, just text") == nil)
        #expect(TinderTokenScript.clean(42) == nil)
    }

    @Test func theScriptWatchesTheHeaderAndLocalStorage() {
        #expect(TinderTokenScript.source.contains("x-auth-token"))
        #expect(TinderTokenScript.source.contains("TinderWeb/APIToken"))
        #expect(TinderTokenScript.source.contains("messageHandlers.goodhourToken"))
    }
}
