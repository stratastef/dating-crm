import UIKit

/// Where "Open in Tinder" (and Hinge, Bumble) takes the user: the links to try, in order, for one card.
///
/// None of the three apps documents a link into one chat. What is known (December 2026):
/// - Tinder's apple-app-site-association claims `https://tinder.com/deeplink/*` for the app. Which paths under it open
///   which screen is not documented, so the chat link below is a guess; if the app does not know it, it opens on its
///   home screen.
/// - Bumble's claims `/nav/*`, `/u/*`, `/@*` and a few more on bumble.com, with no documented chat route.
/// - Hinge's could not be read; its profile share links (`app.hinge.co/<id>`) open the app, and nothing opens a chat.
/// - The custom schemes (`tinder://` and so on) are not documented either: each is tried, and fails harmlessly when
///   the app does not claim it.
/// The App Store page is the last link, so the button always lands somewhere.
enum DatingAppLink {
    struct Target: Equatable {
        let url: URL
        /// Open only if an installed app claims it, never in Safari: for a universal link.
        let appOnly: Bool
    }

    private static let appStoreIDs = ["tinder": "547702041", "hinge": "595287172", "bumble": "930441707"]

    /// True when the card's dating app is one the button can open.
    static func supports(_ app: String) -> Bool { appStoreIDs[app] != nil }

    /// The links to try for a card on `app`, whose match ID there is `externalID`, best first.
    static func targets(app: String, externalID: String?) -> [Target] {
        guard let storeID = appStoreIDs[app] else { return [] }
        var targets: [Target] = []
        func add(_ string: String, appOnly: Bool) {
            if let url = URL(string: string) { targets.append(Target(url: url, appOnly: appOnly)) }
        }
        switch app {
        case "tinder":
            // The synced card's external_id is Tinder's match `_id`.
            if let id = externalID?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), !id.isEmpty {
                add("https://tinder.com/deeplink/messages/\(id)", appOnly: true)
            }
            add("https://tinder.com/deeplink/home", appOnly: true)
            add("tinder://", appOnly: false)
        case "hinge":
            // The synced card's external_id is a Sendbird channel URL, which no Hinge link takes.
            add("hinge://", appOnly: false)
        case "bumble":
            add("https://bumble.com/nav/connections", appOnly: true)
            add("bumble://", appOnly: false)
        default:
            break
        }
        add("https://apps.apple.com/app/id\(storeID)", appOnly: false)
        return targets
    }

    /// Opens the first of the card's links that something on the phone takes.
    @MainActor
    static func open(app: String, externalID: String?) async {
        for target in targets(app: app, externalID: externalID) {
            let options: [UIApplication.OpenExternalURLOptionsKey: Any] =
                target.appOnly ? [.universalLinksOnly: true] : [:]
            if await UIApplication.shared.open(target.url, options: options) { return }
        }
    }
}
