import SwiftUI

/// Sign-in: the phone number, plus an invite code when the server asks for one (the number has no account yet), then
/// the sign-in code the server texts to it. A long press on the title opens the
/// developer sign-in (server URL and API token), for pointing the app at a local stack.
struct SignInView: View {
    let session: Session

    /// The country the number is in, and the number without its dialing code, as Telegram asks for them.
    @State private var region = PhoneNumber.defaultRegion()
    @State private var national = ""
    @State private var showsCountries = false
    @State private var code = ""
    /// The number (E.164) the last code went to; nil while the user types their number.
    /// `DCRM_PHONE=+1…` opens the code step for scripted simulator checks (see `Session.init`). It sends nothing.
    @State private var codeSentTo = ProcessInfo.processInfo.environment["DCRM_PHONE"]
    /// Nil until the server asks for an invite code: the number has no account yet.
    /// `DCRM_INVITE=K7QX-M2PA` shows the field for scripted simulator checks.
    @State private var inviteCode = ProcessInfo.processInfo.environment["DCRM_INVITE"]
    @State private var codeSentAt = Date.now
    @State private var error: String?
    @State private var isWorking = false
    @State private var showsDeveloperSignIn = false
    /// Refused sign-ins, each played as fail. Done, on success, plays at the app's root: this view is gone by then.
    @State private var refusals = 0
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Field { case invite, code }

    /// How long the user waits before asking for a new code.
    private let resendWait: TimeInterval = 30

    /// Spacing, on one 8 pt scale: 8 from a label to its field, 24 between the parts of a step, 40 from the lockup
    /// to the step. Margins are 24, and the column stops at 440 pt on iPad and in landscape.
    private enum Layout {
        static let margin: CGFloat = 24
        static let column: CGFloat = 440
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                Lockup()
                    .onLongPressGesture(minimumDuration: 2) { showsDeveloperSignIn = true }
                Group {
                    if let number = codeSentTo {
                        codeStep(number).transition(stepTransition)
                    } else {
                        phoneStep.transition(stepTransition)
                    }
                }
            }
            .frame(maxWidth: Layout.column, alignment: .leading)
            .padding(.horizontal, Layout.margin)
            .padding(.top, 56)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        // The step's actions sit at the bottom, in thumb reach, and ride above the keyboard while it is up.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Group {
                if let number = codeSentTo {
                    codeActions(number).transition(.opacity)
                } else {
                    phoneActions.transition(.opacity)
                }
            }
            .frame(maxWidth: Layout.column)
            .padding(.horizontal, Layout.margin)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: .systemBackground))
        }
        .scrollDismissesKeyboard(.interactively)
        .tint(.primary)
        .sheet(isPresented: $showsDeveloperSignIn) { DeveloperSignInView(session: session) }
        .sensoryFeedback(.fail, trigger: refusals)
    }

    private var phoneStep: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Sign in with your phone number. We'll text you your Goodhour code.")
                .font(.body.leading(.loose))
                .fontDesign(.serif)
            phoneField
            if let invite = Binding($inviteCode) {
                field("Invite code", text: invite, prompt: "K7QX-M2PA", focus: .invite)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .transition(revealTransition)
            }
            errorLabel
        }
        .sheet(isPresented: $showsCountries) { CountryPicker(region: $region) }
        .onChange(of: region) { national = PhoneNumber.formatted(national, region: region) }
    }

    private var phoneActions: some View {
        Button(isWorking ? "Sending…" : "Send code") { Task { await sendCode() } }
            .buttonStyle(.primaryCapsule)
            .disabled(national.isEmpty || inviteCode == "" || isWorking)
    }

    /// The country's flag and dialing code, which opens the country list, then the number on its own. A pasted or
    /// autofilled "+44 7700 900123" picks the country itself.
    private var phoneField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Phone number")
                .font(.subheadline.weight(.semibold))
                .accessibilityHidden(true)
            AdaptiveStack(spacing: 8) {
                Button { showsCountries = true } label: {
                    Text("\(PhoneNumber.flag(region)) +\(PhoneNumber.codes[region] ?? "")")
                        .font(.title3.monospacedDigit())
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(minHeight: 52)
                        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
                }
                .accessibilityLabel("Country: \(PhoneNumber.name(region)), plus \(PhoneNumber.codes[region] ?? "")")
                .accessibilityHint("Opens the list of countries")
                TextField("Phone number", text: $national, prompt: Text(region == "US" || region == "CA"
                    ? "415 555 0100" : "Number").foregroundStyle(.secondaryText))
                    .font(.title3.monospacedDigit())
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
                    .onChange(of: national) { _, typed in
                        if let full = PhoneNumber.split(typed, near: region) {
                            region = full.region
                            national = PhoneNumber.formatted(full.national, region: full.region)
                        } else {
                            let shown = PhoneNumber.formatted(typed, region: region)
                            if shown != typed { national = shown }
                        }
                    }
            }
        }
    }

    private func codeStep(_ number: String) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("We texted your Goodhour code to \(shown(number)). It is valid for 10 minutes.")
                .font(.body.leading(.loose))
                .fontDesign(.serif)
            field("Your Goodhour code", text: $code, prompt: "6 digits", focus: .code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .onChange(of: code) { _, typed in code = String(typed.filter(\.isNumber).prefix(6)) }
            errorLabel
        }
    }

    /// Sign in, then the two ways out as plain buttons on one line: a new code, and another number. They stack when
    /// large text leaves no room for both.
    private func codeActions(_ number: String) -> some View {
        VStack(spacing: 4) {
            Button(isWorking ? "Signing in…" : "Sign in") { Task { await signIn(number) } }
                .buttonStyle(.primaryCapsule)
                .disabled(code.count != 6 || isWorking)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    resendButton(number)
                    useAnotherNumber
                }
                VStack(spacing: 0) {
                    resendButton(number)
                    useAnotherNumber
                }
            }
            .font(.subheadline.weight(.medium))
        }
    }

    private func resendButton(_ number: String) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let wait = Int(codeSentAt.addingTimeInterval(resendWait).timeIntervalSince(context.date).rounded(.up))
            Button {
                Task { await sendCode(to: number) }
            } label: {
                // Tabular figures, so the countdown does not jitter as it ticks.
                Text(wait > 0 ? "New code in \(wait) s" : "Send a new code").monospacedDigit()
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(wait > 0 || isWorking)
        }
    }

    private var useAnotherNumber: some View {
        Button {
            withAnimation(reveal) {
                codeSentTo = nil
                code = ""
                error = nil
            }
        } label: {
            Text("Use another number").frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    /// An E.164 number as the user typed it: "+1 415 555 0100".
    private func shown(_ number: String) -> String {
        guard let split = PhoneNumber.split(number, near: region),
              let code = PhoneNumber.codes[split.region] else { return number }
        return "+\(code) \(PhoneNumber.formatted(split.national, region: split.region))"
    }

    /// A labelled text field, 52 pt high. The label above it is for the eye; VoiceOver reads the field's title.
    private func field(_ label: String, text: Binding<String>, prompt: String, focus field: Field) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .accessibilityHidden(true)
            TextField(label, text: text, prompt: Text(prompt).foregroundStyle(.secondaryText))
                .font(.title3.monospacedDigit())
                .focused($focus, equals: field)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                // Not `tertiarySystemFill`: the grey prompt would fall just under 4.5:1 on it in light mode.
                .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
        }
    }

    /// The last refusal, in plain words, under the field it is about.
    @ViewBuilder private var errorLabel: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
        }
    }

    /// How fields and steps come and go: a short, critically damped spring, or a plain fade with Reduce Motion.
    private var reveal: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0) }

    /// The invite code field fades in as it drops into place, and the views under it glide down to make room.
    private var revealTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: -12)), removal: .opacity)
    }

    /// The phone step and the code step cross-fade, the new one rising a little.
    private var stepTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity)
    }

    /// Sends a code to `number` (E.164), or to the number typed when nil.
    private func sendCode(to number: String? = nil) async {
        guard let number = number ?? Session.e164(PhoneNumber.e164(region: region, national: national)) else {
            withAnimation(reveal) { error = "Check the number and its country: it looks too short or too long." }
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await session.requestCode(phone: number, inviteCode: inviteCode)
            withAnimation(reveal) {
                codeSentTo = number
                codeSentAt = .now
                code = ""
                error = nil
            }
            focus = .code
        } catch {
            let shown = message(for: error, [
                403: inviteCode == nil
                    ? "No account has this number yet. Enter your invite code to create one."
                    : "That invite code is not valid or was already used. Check it, or ask for a new one.",
                422: "Check the number and its country: it looks too short or too long.",
                429: "Too many codes were sent to this number. Try again in an hour.",
            ])
            let asksForInvite = (error as? APIError)?.status == 403 && inviteCode == nil
            withAnimation(reveal) {
                self.error = shown
                if asksForInvite { inviteCode = "" }
            }
            if asksForInvite { focus = .invite }
        }
    }

    private func signIn(_ number: String) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await session.signIn(phone: number, code: code)
        } catch {
            refusals += 1
            let shown = message(for: error, [
                401: "That code is wrong. Check the text and try again.",
                410: "That code has expired. Send a new code.",
                429: "Too many tries with this code. Send a new code.",
                403: "That invite code was just used to create another account. Ask for a new one.",
            ])
            withAnimation(reveal) { self.error = shown }
        }
    }

    private func message(for error: Error, _ byStatus: [Int: String]) -> String {
        (error as? APIError).flatMap { byStatus[$0.status] }
            ?? "Goodhour could not be reached. Check your connection and try again."
    }
}

/// The developer sign-in: any server URL and an API token from `python -m app.auth`.
private struct DeveloperSignInView: View {
    let session: Session

    @Environment(\.dismiss) private var dismiss
    @State private var serverURL = ""
    @State private var token = ""
    @State private var error: String?
    @State private var isSigningIn = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Server URL", text: $serverURL, prompt: Text("http://localhost:8000"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                    SecureField("API token", text: $token)
                } footer: {
                    Text("Paste the address of your server and the API token it printed for you.")
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                if let error {
                    Label(error, systemImage: "exclamationmark.circle.fill").foregroundStyle(Color.primary)
                }

                Button(isSigningIn ? "Signing in…" : "Sign in") {
                    Task { await signIn() }
                }
                .disabled(serverURL.isEmpty || token.isEmpty || isSigningIn)
            }
            .navigationTitle("Developer sign-in")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func signIn() async {
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            try await session.signIn(serverURL: serverURL, token: token)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
