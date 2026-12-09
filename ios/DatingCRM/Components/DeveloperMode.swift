import Foundation

/// Developer mode: shows what only someone running their own Goodhour server needs, such as pasting a dating app's
/// session token by hand and connecting Hinge (whose token comes from a script in the repository). Off for everyone
/// else, who see one way to connect and plain errors.
///
/// It turns on with the long press on sign-in's lockup (which also opens the developer sign-in), or with a long press
/// on the version line at the bottom of You. A switch under You's Help turns it off again. Kept on this phone only.
enum DeveloperMode {
    /// The `UserDefaults` key, for `@AppStorage(DeveloperMode.key)`.
    static let key = "developerMode"

    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Apps whose connector works for everyone. The rest say "Coming soon" outside developer mode.
    static let releasedApps: Set<String> = ["tinder"]

    /// Whether `app` can be connected on this phone now.
    static func canConnect(_ app: String, developer: Bool = isOn) -> Bool {
        developer || releasedApps.contains(app)
    }
}
