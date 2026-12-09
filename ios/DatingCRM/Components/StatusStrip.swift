import SwiftUI

/// The status strip: the tab view's bottom accessory, on Liquid Glass, while something stops autopilot. It shows
/// the first of the server's messages (`GET /status`, in priority order): a pause with Resume, the AI budget with
/// the day it resets, or a broken connector with Reconnect, which opens Connected apps. Hidden when there is none.
/// The close button hides the message it shows until the server's first message changes. While the phone is offline
/// the strip says that instead, ahead of everything (`Connectivity`): the screens keep what they last showed. Apply it
/// to the `TabView` itself.
struct StatusStrip: ViewModifier {
    let client: APIClient
    /// The selected tab: the strip reloads on every tab change, and every minute.
    let tab: MainTabView.AppTab
    let connectivity: Connectivity

    /// The first of the server's messages, dismissed or not. The strip shows `shown`.
    @State private var message: StatusMessage?
    /// `key(_:)` of the message the user closed; kept across launches, cleared once the first message changes.
    @AppStorage("statusStripDismissed") private var dismissed = ""
    @State private var reconnecting = false
    @State private var loaded = false
    @State private var haptic: Haptic?

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.1, *) {
                content.tabViewBottomAccessory(isEnabled: showing) { strip }
            } else if showing {
                // shortcut: iOS 26.0 cannot hide an accessory, so the tab view is rebuilt when the strip comes or
                // goes and the tabs lose their place. Drop this branch once the deployment target is 26.1.
                content.tabViewBottomAccessory { strip }
            } else {
                content
            }
        }
        .task(id: tab) {
            // A budget reached or a connector broken on the server shows within a minute.
            repeat { await load() } while (try? await Task.sleep(for: .seconds(60))) != nil
        }
        // Back online: what the strip says may have changed meanwhile.
        .onChange(of: connectivity.reconnects) { Task { await load() } }
        .haptic(haptic)
        .sheet(isPresented: $reconnecting, onDismiss: { Task { await load() } }) {
            NavigationStack {
                ConnectedAppsView(client: client)
                    .toolbar { Button("Done") { reconnecting = false } }
            }
        }
    }

    /// The message on the strip: the first one, unless the user closed it.
    private var shown: StatusMessage? {
        Self.shown(message, dismissed: dismissed)
    }

    /// Something to say: offline, or a message the user has not closed.
    private var showing: Bool { connectivity.isOffline || shown != nil }

    @ViewBuilder private var strip: some View {
        if let since = connectivity.offlineSince {
            HStack(spacing: 10) {
                Image(systemName: "wifi.slash")
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
                Text(Connectivity.text(since: since))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                // Nothing to tap: the phone tries again by itself once the connection is back.
                Text("Retrying")
                    .foregroundStyle(.secondaryText)
            }
            .font(.subheadline)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityShowsLargeContentViewer()
        } else if let message = shown {
            HStack(spacing: 10) {
                Image(systemName: icon(message))
                    .foregroundStyle(.accent)  // the strip waits on the user
                    .accessibilityHidden(true)
                Text(text(message))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityShowsLargeContentViewer()
                Spacer(minLength: 0)
                switch message.kind {
                case .paused:
                    action("Resume") {
                        haptic = Haptic(.press)  // a pause turned off
                        _ = try? await client.setPaused(false, app: message.app)
                        await load()
                    }
                case .connectorAlert:
                    action("Reconnect") { reconnecting = true }
                case .budgetReached:
                    EmptyView()
                }
                Button {
                    withAnimation { dismissed = Self.key(message) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide")
            }
            .font(.subheadline)
            // The accessory's height is fixed, like the tab bar's: larger text would truncate. Long press shows
            // the text in the Large Content Viewer instead.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.leading, 16)
            .padding(.trailing, 2)
        }
    }

    private func text(_ message: StatusMessage) -> String {
        let app = message.app?.capitalized
        return switch message.kind {
        case .paused: app.map { "\($0) paused" } ?? "Autopilot paused"
        case .budgetReached: "AI budget reached. Resets \(message.resetsAt.map { RelativeTime.day($0) } ?? "next month")"
        case .connectorAlert: "\(app ?? "A dating app") disconnected"
        }
    }

    private func icon(_ message: StatusMessage) -> String {
        switch message.kind {
        case .paused: "pause.fill"
        case .budgetReached: "dollarsign.circle"
        case .connectorAlert: "exclamationmark.triangle"
        }
    }

    private func action(_ title: String, _ run: @escaping () async -> Void) -> some View {
        Button(title) { Task { await run() } }
            .fontWeight(.semibold)
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
    }

    /// A failed load keeps the last strip: the screens show their own errors.
    private func load() async {
        guard let messages = try? await client.status() else { return }
        // Not on the first load: a strip that was already there at launch is no news.
        if loaded && Self.fails(from: message, to: messages.first) { haptic = Haptic(.fail) }
        message = messages.first
        dismissed = Self.dismissed(dismissed, first: message)
        loaded = true
    }

    /// Names a message for `dismissed`: its kind and app.
    static func key(_ message: StatusMessage) -> String {
        "\(message.kind.rawValue):\(message.app ?? "")"
    }

    /// The strip shows the first message unless the user closed that same message.
    static func shown(_ first: StatusMessage?, dismissed: String) -> StatusMessage? {
        guard let first, key(first) != dismissed else { return nil }
        return first
    }

    /// A closed message stays closed while it is still the first one. Once the server's first message is another
    /// (or none), the closing is forgotten, so a later pause or alert shows again.
    static func dismissed(_ dismissed: String, first: StatusMessage?) -> String {
        first.map(key) == dismissed ? dismissed : ""
    }

    /// Fail plays when the strip starts to say the AI budget is reached or a connector signed out. A pause is the
    /// user's own doing.
    static func fails(from old: StatusMessage?, to new: StatusMessage?) -> Bool {
        guard let new, new.kind != .paused else { return false }
        return new.kind != old?.kind || new.app != old?.app
    }
}
