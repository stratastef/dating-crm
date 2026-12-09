import SwiftUI

/// Connect or Reconnect a dating app: the app's tile, three plain promises (what Goodhour reads, what it sends, what it
/// never sees), and one button. Tinder: sign in to Tinder inside the app (see `TinderSignInView`). Pasting a session
/// token is only in developer mode (`DeveloperMode`), and so is Hinge, whose token comes from a script; outside it,
/// Hinge says "Coming soon". The server stores the token, turns the connector on and syncs at once.
struct ConnectAppSheet: View {
    let client: APIClient
    let app: String
    let onConnected: () -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(DeveloperMode.key) private var developerMode = false
    @State private var token = ""
    @State private var error: (text: String, details: String?)?
    @State private var connecting = false
    @State private var signingIn = false
    @State private var showsPaste = false

    /// How to paste each connector's session token by hand. Tinder shows it only in a desktop browser's
    /// developer tools, so this is the fallback when in-app sign-in finds no token.
    static let steps = [
        "tinder": [
            "You need a computer for this. On it, sign in at tinder.com in Chrome or Firefox.",
            "Open the developer tools (F12, or Option\u{2011}Command\u{2011}I on a Mac), choose the Network tab and reload the page.",
            "Click any request to api.gotinder.com and copy the value of its X-Auth-Token request header.",
            "Paste it below. A Mac signed in to your Apple Account shares its clipboard with this iPhone.",
        ],
        // shortcut: Hinge has no website to copy a token from, so a script signs in by text message.
        "hinge": [
            "You need a computer with this app's code for this. In its folder, run: uv run python -m app.hinge_login +1 and your Hinge phone number.",
            "Type the code Hinge texts you, and the one it emails you if it asks.",
            "It prints one line that starts with {\"token\". Copy all of it.",
            "Paste it below. A Mac signed in to your Apple Account shares its clipboard with this iPhone.",
        ],
    ]

    private var name: String { app.capitalized }
    /// Apps that sign in inside the app instead of pasting a token.
    private var signsIn: Bool { app == "tinder" }
    private var canConnect: Bool { DeveloperMode.canConnect(app, developer: developerMode) }
    private var trimmed: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 12) {
                        AppTile(app: app)
                        Text("Connect \(name)")
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                    }
                    if canConnect {
                        promises
                        if let error {
                            PlainError(text: error.text, details: error.details)
                        }
                        if signsIn {
                            signInButton
                        }
                        if developerMode {
                            pasteSection
                        }
                    } else {
                        comingSoon
                    }
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $signingIn) {
                TinderSignInView { token, headers in
                    signingIn = false
                    Task { await connect(token, headers: headers) }
                }
            }
        }
        .tint(.primary)
        .onAppear { showsPaste = !signsIn }
    }

    /// What connecting does, in three lines: the trust moment, before anything signs in.
    private var promises: some View {
        VStack(alignment: .leading, spacing: 18) {
            Promise(symbol: "eye", title: "Reads your matches and chats",
                    detail: "So Review and the Pipeline fill themselves")
            Promise(symbol: "paperplane", title: "Sends only what you allow",
                    detail: "You approve each message unless you turn on autopilot")
            Promise(symbol: "key", title: "Never sees your password",
                    detail: signsIn
                        ? "You sign in on \(name)'s own page. Disconnect any time."
                        : "Only the session \(name) gives back is kept. Disconnect any time.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var signInButton: some View {
        if connecting {
            HStack(spacing: 10) {
                ProgressView()
                Text("Connecting \(name)\u{2026}").foregroundStyle(.secondaryText)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        } else {
            Button("Sign in to \(name)") {
                SetupHaptics.proceed()
                error = nil
                signingIn = true
            }
            .buttonStyle(.primaryCapsule)
        }
    }

    /// Outside developer mode, an app whose connector is not out yet.
    private var comingSoon: some View {
        VStack(spacing: 8) {
            Text("Coming soon")
                .font(.headline)
            Text("Goodhour can't connect \(name) yet. Until it can, it drafts for \(name) and you copy each message across.")
                .multilineTextAlignment(.center)
                .fontDesign(.serif)
                .foregroundStyle(.secondaryText)
        }
        .padding(.top, 8)
    }

    /// Developer mode only: the session token, pasted by hand. For Tinder it is folded under the sign-in.
    @ViewBuilder private var pasteSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsPaste {
                Text("Paste a session token").font(.headline)
                ForEach(Array((Self.steps[app] ?? []).enumerated()), id: \.offset) { number, step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(number + 1).").monospacedDigit()
                        Text(step).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.subheadline)
                    .fontDesign(.serif)
                }
                // The system placeholder grey is under 4.5:1.
                SecureField("Session token", text: $token, prompt: Text("Session token").foregroundStyle(.secondaryText))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                    .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
                Button("Connect \(name)") { Task { await connect(trimmed) } }
                    .buttonStyle(PrimaryCapsuleStyle(filled: !signsIn))
                    .disabled(trimmed.isEmpty || connecting)
                Text("The token is a password for your \(name) account. Paste it only here.")
                    .font(.footnote)
                    .fontDesign(.serif)
                    .foregroundStyle(.secondaryText)
            } else {
                Button("Developer: paste a session token") { withAnimation { showsPaste = true } }
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }

    private func connect(_ token: String, headers: [String: String]? = nil) async {
        connecting = true
        defer { connecting = false }
        do {
            try await client.connect(app: app, token: token, headers: headers)
        } catch {
            self.error = ("Goodhour couldn't connect \(name). Try again in a minute.", errorDetails(error))
            return
        }
        // The server syncs at once. If Tinder refuses the server, say so here rather than closing on a
        // connection that is already broken.
        if var refused = await firstSyncRefusal() {
            if app == "tinder" {
                // The first call the server's sync makes, from this phone: tells a refused server (its address)
                // apart from a refused session.
                let phone = await TinderTokenScript.matchesStatus(token: token, headers: headers ?? [:])
                refused += "\nFrom this phone, Tinder answers \(phone.map(String.init) ?? "nothing") to the same request."
            }
            self.error = ("\(name) signed you in, then stopped Goodhour from reading your matches. Try again later.", refused)
            return
        }
        onConnected()
        dismiss()
    }

    /// The technical reason the first sync failed, if the app turns broken within a few seconds of connecting.
    private func firstSyncRefusal() async -> String? {
        for _ in 0..<4 {
            try? await Task.sleep(for: .seconds(2))
            guard let state = try? await client.connectedApps().first(where: { $0.app == app }) else { continue }
            if state.state == .broken {
                let detail = state.alert?.error ?? state.alert?.reason ?? "it refused the session"
                return "Refused Goodhour's server: \(detail)"
            }
        }
        return nil
    }
}

/// The app's tile: its initial on its color, the size of an app icon on the Home Screen. Not the app's logo.
struct AppTile: View {
    let app: String

    private var color: Color {
        switch app {
        case "tinder": Color(red: 0.99, green: 0.27, blue: 0.4)
        case "hinge": Color(white: 0.16)
        case "bumble": Color(red: 1, green: 0.78, blue: 0.13)
        default: .accent
        }
    }

    var body: some View {
        Text(app.prefix(1).lowercased())
            .font(.system(size: 34, weight: .heavy, design: .rounded))
            .foregroundStyle(app == "bumble" ? Color.black : Color.white)
            .frame(width: 64, height: 64)
            .background(color.gradient, in: .rect(cornerRadius: 15))
            .accessibilityHidden(true)
    }
}

/// One promise on the Connect sheet: a symbol, a line, and a quieter line under it.
private struct Promise: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 36, height: 36)
                .background(Color(uiColor: .secondarySystemFill), in: .rect(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.subheadline).foregroundStyle(.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
