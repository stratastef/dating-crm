import SwiftUI

/// Connect or Reconnect. Tinder: sign in to Tinder inside the app (see `TinderSignInView`), with pasting a
/// session token as the fallback. Other apps: step-by-step instructions to get the token, and a field to paste it.
/// The server stores the token, turns the connector on and syncs at once.
struct ConnectAppSheet: View {
    let client: APIClient
    let app: String
    let onConnected: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var error: String?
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
    private var trimmed: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                if signsIn {
                    signInSection
                }
                if !signsIn || showsPaste {
                    pasteSections
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Connect \(name)")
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
    }

    private var signInSection: some View {
        Section {
            Text("Sign in to Tinder as you normally would. Goodhour keeps only the session Tinder gives back, never your password.")
                .fontDesign(.serif)
            if connecting {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Connecting \(name)\u{2026}").foregroundStyle(.secondaryText)
                }
                .frame(minHeight: 44)
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            Button("Sign in to \(name)") {
                error = nil
                signingIn = true
            }
            .buttonStyle(.primaryCapsule)
            .listRowSeparator(.hidden)
            .disabled(connecting)
            if !showsPaste {
                Button("Paste a session token instead") { withAnimation { showsPaste = true } }
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .listRowSeparator(.hidden)
            }
        }
    }

    @ViewBuilder private var pasteSections: some View {
        Section {
            ForEach(Array((Self.steps[app] ?? []).enumerated()), id: \.offset) { number, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(number + 1).").monospacedDigit()
                    Text(step)
                }
                .fontDesign(.serif)
            }
        } header: {
            Text("Get your \(name) session token").foregroundStyle(Color.primary)
        }
        Section {
            // The system placeholder grey is under 4.5:1.
            SecureField("Session token", text: $token, prompt: Text("Session token").foregroundStyle(.secondaryText))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(minHeight: 44)
            if let error, !signsIn {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            Button("Connect \(name)") { Task { await connect(trimmed) } }
                .buttonStyle(.primaryCapsule)
                .listRowSeparator(.hidden)
                .disabled(trimmed.isEmpty || connecting)
        } footer: {
            Text("The token is a password for your \(name) account. Paste it only here.")
                .fontDesign(.serif)
                .foregroundStyle(.secondaryText)
        }
    }

    private func connect(_ token: String, headers: [String: String]? = nil) async {
        connecting = true
        defer { connecting = false }
        do {
            try await client.connect(app: app, token: token, headers: headers)
        } catch {
            self.error = error.localizedDescription
            return
        }
        // The server syncs at once. If Tinder refuses the server, say so here rather than closing on a
        // connection that is already broken.
        if var refused = await firstSyncRefusal() {
            if app == "tinder" {
                // The first call the server's sync makes, from this phone: tells a refused server (its address)
                // apart from a refused session.
                let phone = await TinderTokenScript.matchesStatus(token: token, headers: headers ?? [:])
                refused += " From this phone, Tinder answers \(phone.map(String.init) ?? "nothing") to the same request."
            }
            self.error = refused
            return
        }
        onConnected()
        dismiss()
    }

    /// The reason the first sync failed, if the app turns broken within a few seconds of connecting.
    private func firstSyncRefusal() async -> String? {
        for _ in 0..<4 {
            try? await Task.sleep(for: .seconds(2))
            guard let state = try? await client.connectedApps().first(where: { $0.app == app }) else { continue }
            if state.state == .broken {
                let detail = state.alert?.error ?? state.alert?.reason ?? "it refused the session"
                return "\(name) signed you in, but refused Goodhour's server: \(detail). Try again, or paste a token."
            }
        }
        return nil
    }
}
