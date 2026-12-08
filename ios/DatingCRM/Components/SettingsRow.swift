import SwiftUI

/// A settings row the way iOS Settings draws one: an SF Symbol on a rounded square, the title, then the row's
/// current value in grey, or a dot when it needs the user. Use it as a `NavigationLink` or `Toggle` label in an
/// inset grouped list. The separator starts under the title, past the icon.
struct SettingsLabel: View {
    let title: String
    let symbol: String
    var value: String?
    /// Something here waits on the user, such as a dating app that signed out: an accent dot before the value.
    var attention = false

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol)
            Text(title)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 8)
            if attention {
                Circle().fill(.accent).frame(width: 8, height: 8)
                    .accessibilityLabel("Needs you")
            }
            if let value {
                Text(value)
                    .foregroundStyle(.secondaryText)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The SF Symbol of a settings row, on a 30 pt rounded square in the system fill. Hidden from VoiceOver: the row
/// says its title.
struct SettingsIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 30, height: 30)
            .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

/// A connected dating app's state as a dot: green while it works, the accent when it signed out or broke.
struct AppDot: View {
    let state: ConnectorState

    var body: some View {
        Circle()
            .fill(state == .broken ? AnyShapeStyle(Color.accent) : AnyShapeStyle(Color.green))
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}
