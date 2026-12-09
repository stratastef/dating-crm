import SwiftUI

/// Connect or Reconnect. Tinder: sign in to Tinder inside the app (see `TinderSignInView`), and the phone syncs it
/// from then on (`TinderPhoneSync`): no token goes to the server, so the server never calls Tinder. Other apps:
/// step-by-step instructions to get the token, and a field to paste it; the server stores the token, turns the
/// connector on and syncs at once.
struct ConnectAppSheet: View {
    let client: APIClient
    let app: String
    let onConnected: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var error: String?
    @State private var connecting = false
    @State private var signingIn = false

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
    private var trimmed: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                if signsIn {
                    signInSection
                }
                if !signsIn {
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
                TinderSignInView {
                    signingIn = false
                    Task { await connectOnPhone() }
                }
            }
        }
    }

    private var signInSection: some View {
        Section {
            Text("""
            Sign in to Tinder as you normally would. Tinder stays signed in on this phone only, and Goodhour reads \
            your matches from here when you open it. Goodhour never sees your password.
            """)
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

    /// Tinder signed in on this phone: the server stops calling Tinder, and the first phone sync starts now. It
    /// runs in the background at a person's pace, so the sheet closes without waiting for it.
    private func connectOnPhone() async {
        connecting = true
        defer { connecting = false }
        do {
            try await client.syncTinderOnPhone()
        } catch {
            self.error = error.localizedDescription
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
            self.error = error.localizedDescription
            return
        }
        // The server syncs at once. If the app refuses the server, say so here rather than closing on a
        // connection that is already broken.
        if let refused = await firstSyncRefusal() {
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
                return "\(name) took the token, but refused Goodhour's server: \(detail). Try again with a fresh token."
            }
        }
        return nil
    }
}
