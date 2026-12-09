import SwiftUI

// A3 colors (ADR 0009). The app is black and white: `MainTabView` tints buttons, links and the selected tab with
// `.primary`, so the accent never lands on a control by default.
extension ShapeStyle where Self == Color {
    /// Indigo, only for what waits on the user: the Waiting for you header, hot leads, overdue times, the review
    /// count and Today's counter. Never on buttons, links or the selected tab.
    static var accent: Color { Color(light: 0x4F46E5, dark: 0xA5B4FC) }

    /// Pink, only for hot leads: Today's header sentence ("2 of them hot"), the ring round a hot face on the Pipeline,
    /// the color field's warm tone. 4.5:1 or more on the page in light and dark.
    static var hot: Color { Color(light: 0xBE185D, dark: 0xF472B6) }

    /// Behind monograms and accent tiles.
    static var accentSoft: Color { Color(light: 0xEEF0FF, dark: 0x1E1B4B) }

    /// Metadata, times and captions. The system `.secondary` is 3.5:1 on white; this is 5:1 or more.
    static var secondaryText: Color { Color(light: 0x6C6C70, dark: 0x98989F) }

    /// Swipe only: Goodhour's "not sure" (its stamp, its pile, the question's bubble). On photos and the dark page.
    static var unsure: Color { Color(light: 0xB45309, dark: 0xFFD08A) }

    /// Swipe only: the dashed border of Goodhour speaking on a card, as the chat's dashed draft.
    static var speaking: Color { Color(light: 0x6366F1, dark: 0xA5B4FC) }

    /// Swipe only: the streak pill and the hold-to-send fill.
    static var swipeGlow: Color { Color(light: 0xE0E5FF, dark: 0xC9D2FF) }
}

private extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: .dynamic(light: UIColor(rgb: light), dark: UIColor(rgb: dark)))
    }
}

extension UIColor {
    /// A color that follows light and dark mode. SwiftUI resolves it on its render thread while it animates, so the
    /// provider must not be main-actor isolated (the target's default): an isolated one traps there.
    nonisolated static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { @Sendable traits in traits.userInterfaceStyle == .dark ? dark : light }
    }
}

private extension UIColor {
    nonisolated convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1)
    }
}

/// A capsule in the label color: black in light mode, white in dark. For the one main action of a screen or item.
/// Not `filled`, it sits on the system fill like a secondary capsule, and fills in when it turns true (setup's
/// Continue, which fills once the page has an answer).
struct PrimaryCapsuleStyle: ButtonStyle {
    var filled: Bool

    @Environment(\.isEnabled) private var isEnabled

    init(filled: Bool = true) {
        self.filled = filled
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            // Unfilled, the title is grey, so it never reads as the same button as a secondary capsule beside it.
            .foregroundStyle(filled ? Color(uiColor: .systemBackground) : Color.secondaryText)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                Capsule().fill(filled ? Color.primary : Color(uiColor: .tertiarySystemFill))
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .animation(.snappy(duration: 0.25), value: filled)
    }
}

/// A capsule on the system fill, for the actions next to a primary one.
struct SecondaryCapsuleStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

extension ButtonStyle where Self == PrimaryCapsuleStyle {
    static var primaryCapsule: Self { .init() }
}

extension ButtonStyle where Self == SecondaryCapsuleStyle {
    static var secondaryCapsule: Self { .init() }
}
