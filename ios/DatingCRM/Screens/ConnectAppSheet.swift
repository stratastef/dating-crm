import SwiftUI

/// Connect or Reconnect a dating app: the app's tile, three plain promises (what Goodhour reads, what it sends, what it
/// never sees), and one button. Tinder: sign in to Tinder inside the app (see `TinderSignInView`), and the phone syncs
/// it from then on (`TinderPhoneSync`): no token goes to the server, so the server never calls Tinder, and there is
/// no token paste for Tinder even in developer mode. Pasting a session token is only in developer mode
/// (`DeveloperMode`), and so is Hinge, whose token comes from a script; outside it, Hinge says "Coming soon". For a
/// pasted token the server stores it, turns the connector on and syncs at once.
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

    /// How to paste each connector's session token by hand. Not Tinder: a pasted token would put the server back
    /// to calling Tinder, which got an account locked on 2026-12-08.
    static let steps = [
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
                        // Never for Tinder: a pasted token would put the server back to calling Tinder.
                        if developerMode && !signsIn {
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
                TinderSignInView {
                    signingIn = false
                    Task { await connectOnPhone() }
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
                        ? "You sign in on \(name)'s own page, and it stays signed in on this phone only."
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

    /// Tinder signed in on this phone: the server stops calling Tinder, and the first phone sync starts now. It
    /// runs in the background at a person's pace, so the sheet closes without waiting for it.
    private func connectOnPhone() async {
        connecting = true
        defer { connecting = false }
        do {
            try await client.syncTinderOnPhone()
        } catch {
            self.error = ("Goodhour couldn't connect \(name). Try again in a minute.", errorDetails(error))
            return
        }
        Task { await TinderPhoneSync.shared.run(client: client) }
        onConnected()
        dismiss()
    }

    private func connect(_ token: String) async {
        connecting = true
        defer { connecting = false }
        do {
            try await client.connect(app: app, token: token)
        } catch {
            self.error = ("Goodhour couldn't connect \(name). Check the token and try again.", errorDetails(error))
            return
        }
        // The server syncs at once. If the app refuses the server, say so here rather than closing on a
        // connection that is already broken.
        if let refused = await firstSyncRefusal() {
            self.error = ("\(name) took the token, then stopped Goodhour from reading your matches. Try again later.", refused)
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
