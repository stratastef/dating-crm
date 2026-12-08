import Foundation
import Testing
@testable import DatingCRM

/// "Open in Tinder": the links the card's button tries, best first, always ending on the App Store.
struct DatingAppLinkTests {
    @Test func triesTheTinderChatThenTheAppThenTheAppStore() {
        let targets = DatingAppLink.targets(app: "tinder", externalID: "5f1a")

        #expect(targets.map(\.url.absoluteString) == [
            "https://tinder.com/deeplink/messages/5f1a",
            "https://tinder.com/deeplink/home",
            "tinder://",
            "https://apps.apple.com/app/id547702041",
        ])
        // A universal link never falls through to Safari: the next link is tried instead.
        #expect(targets.map(\.appOnly) == [true, true, false, false])
    }

    @Test func skipsTheChatLinkOnACardAddedByHand() {
        let urls = DatingAppLink.targets(app: "tinder", externalID: nil).map(\.url.absoluteString)

        #expect(urls.first == "https://tinder.com/deeplink/home")
    }

    @Test func opensHingeAndBumbleOnTheirHomeScreen() {
        #expect(DatingAppLink.targets(app: "hinge", externalID: "sendbird_group_channel_1").map(\.url.absoluteString) == [
            "hinge://", "https://apps.apple.com/app/id595287172",
        ])
        #expect(DatingAppLink.targets(app: "bumble", externalID: nil).map(\.url.absoluteString) == [
            "https://bumble.com/nav/connections", "bumble://", "https://apps.apple.com/app/id930441707",
        ])
    }

    @Test func hasNoButtonForOtherApps() {
        #expect(!DatingAppLink.supports("feeld"))
        #expect(DatingAppLink.targets(app: "feeld", externalID: "x").isEmpty)
    }
}
