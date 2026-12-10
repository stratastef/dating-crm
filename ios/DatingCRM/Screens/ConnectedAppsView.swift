import SwiftUI

/// Connected apps: each dating app's connector state, with Connect or Reconnect, and the choice to keep an app
/// copilot-only. Under You; the setup step shows the same view.
struct ConnectedAppsView: View {
    let client: APIClient

    @State private var apps: [ConnectedApp] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var connecting: ConnectedApp?
    @State private var choosingCopilotOnly: ConnectedApp?
    @State private var toast: Toast?
    @AppStorage(DeveloperMode.key) private var developerMode = false

    var body: some View {
        List {
            if let error {
                ErrorRow(text: error, retry: load)
            }
            if !loaded && error == nil {
                SkeletonRows(kind: .text, count: 3)
            }
            // What needs the user first: a broken app, then one not connected yet.
            ForEach(YouSummary.sortedForAttention(apps)) { app in
                row(app)
            }
        }
        .navigationTitle("Connected apps")
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $connecting) { app in
            ConnectAppSheet(client: client, app: app.app) {
                toast = Toast(text: "\(app.app.capitalized) connected. Syncing now.")
                Task { await load() }
            }
        }
        .confirmationDialog(
            "Keep \(choosingCopilotOnly?.app.capitalized ?? "") copilot-only?",
            isPresented: Binding { choosingCopilotOnly != nil } set: { if !$0 { choosingCopilotOnly = nil } },
            titleVisibility: .visible,
            presenting: choosingCopilotOnly
        ) { app in
            Button("Copilot only") {
                Task {
                    await run {
                        try await client.chooseCopilotOnly(app: app.app)
                        // Tinder's session lives on this phone: sign it out here too.
                        if app.app == "tinder" { await TinderWebSession.forget() }
                    }
                }
            }
        } message: { app in
            Text("""
            Nothing syncs, sends or swipes on \(app.app.capitalized), and the server forgets its session token. \
            The app drafts and you copy. Connect again any time.
            """)
        }
        .toast($toast)
    }

    private func row(_ app: ConnectedApp) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveStack {
                // Full width, so the time sits at the trailing edge, or under the name at accessibility sizes.
                HStack(spacing: 8) {
                    if app.state == .connected || app.state == .broken { AppDot(state: app.state) }
                    Text(app.app.capitalized).font(.headline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let alert = app.alert {
                    TimeAgoText(date: alert.createdAt).font(.subheadline).foregroundStyle(.secondaryText)
                }
                // A working app gets no buttons, only a problem does; its rarer actions wait in this menu.
                if app.state == .connected {
                    Menu {
                        Button("Reconnect") { connecting = app }
                        Button("Copilot only") { choosingCopilotOnly = app }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("More for \(app.app.capitalized)")
                }
            }
            status(app)
            AdaptiveStack(spacing: 10) {
                switch app.state {
                case .notConnected where !DeveloperMode.canConnect(app.app, developer: developerMode),
                     .copilotOnly where !DeveloperMode.canConnect(app.app, developer: developerMode):
                    Text("Coming soon").font(.subheadline.weight(.semibold)).foregroundStyle(.secondaryText)
                case .notConnected:
                    Button("Connect") { connecting = app }.buttonStyle(.primaryCapsule)
                    copilotOnlyButton(app)
                case .broken:
                    Button("Reconnect") { connecting = app }.buttonStyle(.primaryCapsule)
                    copilotOnlyButton(app)
                case .connected:
                    EmptyView()
                case .copilotOnly:
                    Button("Connect") { connecting = app }.buttonStyle(.secondaryCapsule)
                case .noConnector:
                    EmptyView()
                }
            }
        }
        .padding(.vertical, 6)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }  // not inset to the warning label's text
    }

    @ViewBuilder private func status(_ app: ConnectedApp) -> some View {
        let name = app.app.capitalized
        switch app.state {
        case .connected where app.onPhone == true:
            Text("Connected on this phone. \(name) updates when you open Goodhour, and you copy drafts into \(name).")
                .foregroundStyle(.secondaryText)
        case .connected:
            Text("Connected. Matches sync every 15 minutes, and Send works.").foregroundStyle(.secondaryText)
        case .broken:
            // A broken connector waits on the user, so it takes the accent.
            Label(brokenText(app.alert, name: name), systemImage: "exclamationmark.triangle").foregroundStyle(.accent)
            if let detail = app.alert?.error {
                // What the app answered (status and URL), so a refusal can be told apart from a ban.
                explanation(detail)
            }
            explanation("Reconnecting does not resume autopilot. Resume it under Autopilot.")
        case .copilotOnly:
            explanation("Copilot only. The app drafts and you copy. Connect to sync and send again.")
        case .notConnected where !DeveloperMode.canConnect(app.app, developer: developerMode):
            explanation("Goodhour can't connect \(name) yet. It drafts for \(name) and you copy each message.")
        case .notConnected:
            explanation("Not connected. Connect to sync matches and send from here.")
        case .noConnector:
            explanation("No connector yet. The app drafts for \(name) and you copy each message into \(name).")
        }
    }

    private func brokenText(_ alert: ConnectorAlert?, name: String) -> String {
        let why = alert?.reason == "ban signal" ? "\(name) refused the account, which can mean a ban" : "\(name) ended the session"
        return "Stopped working: \(why)."
    }

    private func copilotOnlyButton(_ app: ConnectedApp) -> some View {
        Button("Copilot only") { choosingCopilotOnly = app }.buttonStyle(.secondaryCapsule)
    }

    private func explanation(_ text: String) -> some View {
        Text(text).fontDesign(.serif).foregroundStyle(.secondaryText)
    }

    private func load() async {
        await run {}
    }

    /// Runs one server call, then reloads the states. A failure shows on top of the list.
    private func run(_ action: () async throws -> Void) async {
        do {
            try await action()
            apps = try await client.connectedApps()
            loaded = true
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
