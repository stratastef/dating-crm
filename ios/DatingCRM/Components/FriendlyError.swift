import Foundation

/// Puts a failed call into plain words for the screen: what happened and what to do, never the system's text or a
/// status code. Every error a screen shows goes through `friendly`; a screen that knows what failed leads with that
/// ("The rating didn't save.") and adds `friendly` only when it says more than "try again".
enum FriendlyError {
    static let offline = "You're offline. Goodhour tries again once you're back."
    static let noAnswer = "Goodhour's server didn't answer. Try again in a minute."
    static let serverTrouble = "Goodhour's server had a problem. Try again in a minute."
    static let signedOut = "You've been signed out. Sign in again to carry on."
    static let notAllowed = "That isn't open to your account."
    static let gone = "That's gone. It may have changed on another phone. Pull to refresh."
    static let changed = "That changed meanwhile. Pull to refresh, then try again."
    static let tooMany = "Too many tries at once. Wait a minute, then try again."
    static let unreadable = "Goodhour couldn't read the server's answer. Updating the app may fix it."
    static let other = "Something went wrong. Try again."

    static func message(for error: any Error) -> String {
        if let api = error as? APIError { return message(status: api.status) }
        if let url = error as? URLError { return message(url: url.code) }
        if error is DecodingError { return unreadable }
        // `URLSession` sometimes hands back a bridged `NSError` rather than a `URLError`.
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return message(url: URLError.Code(rawValue: ns.code)) }
        return other
    }

    static func message(status: Int) -> String {
        switch status {
        case 401: signedOut
        case 403: notAllowed
        case 404, 410: gone
        case 409, 412: changed
        case 429: tooMany
        case 500...: serverTrouble
        default: other
        }
    }

    static func message(url code: URLError.Code) -> String {
        isOffline(code) ? offline : noAnswer
    }

    /// The phone has no connection: the status strip says so once for every screen (`Connectivity`).
    static func isOffline(_ error: any Error) -> Bool {
        if let url = error as? URLError { return isOffline(url.code) }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && isOffline(URLError.Code(rawValue: ns.code))
    }

    private static func isOffline(_ code: URLError.Code) -> Bool {
        [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff].contains(code)
    }
}

extension Error {
    /// This error in plain words (`FriendlyError`), for the screen.
    var friendly: String { FriendlyError.message(for: self) }
}
