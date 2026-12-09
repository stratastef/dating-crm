import SwiftUI

/// Sign-in, as the first page of onboarding (docs/modules/sign-in.md, "On the phone"): Goodhour's messages over setup's
/// color field, and the answers in setup's glass panel at the bottom. Goodhour says what it is and asks for the phone
/// number; the number goes up as a sent text. A number with no account gets asked for an invite code. Then "Sent. It's
/// 6 digits." and six code boxes: the sixth digit signs in, with no button.
///
/// A long press on the lockup turns on developer mode and opens the developer sign-in (server URL and API token), for
/// pointing the app at a local stack.
struct SignInView: View {
    let session: Session

    /// The country the number is in, and the number without its dialing code, as Telegram asks for them.
    @State private var region = PhoneNumber.defaultRegion()
    @State private var national = ""
    @State private var showsCountries = false
    @State private var code = ""
    /// The number (E.164) the user sent, shown as their text: set once the server sent a code or asked for an invite.
    /// `DCRM_PHONE=+1…` opens the code step for scripted simulator checks (see `Session.init`). It sends nothing.
    @State private var sentNumber = ProcessInfo.processInfo.environment["DCRM_PHONE"]
    /// Whether a code went to `sentNumber`.
    @State private var codeSent = ProcessInfo.processInfo.environment["DCRM_PHONE"] != nil
    /// Whether the server asked for an invite code: the number has no account yet.
    /// `DCRM_INVITE=K7QX-M2PA` asks for it in scripted simulator checks.
    @State private var asksInvite = ProcessInfo.processInfo.environment["DCRM_INVITE"] != nil
    @State private var invite = ProcessInfo.processInfo.environment["DCRM_INVITE"] ?? ""
    /// The invite code the code went out with, shown as the user's text.
    @State private var sentInvite: String?
    @State private var codeSentAt = Date.now
    @State private var error: Refusal?
    @State private var isWorking = false
    @State private var showsDeveloperSignIn = false
    /// Goodhour's lines that have finished arriving. The next line, and the panel, wait for the one before.
    @State private var arrived: Set<Line> = []
    /// Refused sign-ins, each played as fail. Done, on success, plays at the app's root: this view is gone by then.
    @State private var refusals = 0
    @AppStorage(DeveloperMode.key) private var developerMode = false
    @FocusState private var focus: Field?
    @Environment(\.motionReduced) private var motionReducedAbove
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True while the splash covers the app: Goodhour's first line waits for it to go.
    @Environment(\.tourHeld) private var held

    private enum Field { case number, invite, code }

    /// Goodhour's lines, in the order they can arrive.
    private enum Line: Hashable { case hello, askNumber, askInvite, codeSent }

    /// A refusal in plain words, and the technical reason behind "Details".
    private struct Refusal: Equatable {
        let text: String
        var details: String?
    }

    /// How long the user waits before asking for a new code.
    private let resendWait: TimeInterval = 30

    /// The column stops at 440 pt on iPad and in landscape.
    private let column: CGFloat = 440

    /// `MotionReducedReader` sits on this view's own body; read Reduce Motion here as well, as setup does.
    private var motionReduced: Bool { motionReducedAbove || reduceMotion }

    /// The line the panel waits for: the last one Goodhour has to say on this step.
    private var lastLine: Line {
        codeSent ? .codeSent : asksInvite ? .askInvite : .askNumber
    }

    /// The step the panel shows.
    private var step: Field { codeSent ? .code : asksInvite ? .invite : .number }

    /// The keyboard's real top, bar included, which the panel keeps `keyboardGap` above.
    @State private var keyboard = KeyboardTop()

    /// The panel's gap above the keyboard, and above the home indicator while the keyboard is down: the panel's own
    /// inner margin, so the glass reads as sitting on the keyboard with the same air as inside it.
    private let keyboardGap: CGFloat = 12

    private var panelShown: Bool { arrived.contains(lastLine) || motionReduced }

    var body: some View {
        // Read outside the keyboard, so `safeAreaInsets.bottom` is the home indicator's alone.
        GeometryReader { screen in
            content(homeIndicator: screen.safeAreaInsets.bottom)
        }
        .ignoresSafeArea(.keyboard)
        // The app's root look: sign-in is shown outside the tabs, like setup.
        .tint(.primary)
        .modifier(MotionReducedReader())
        .sheet(isPresented: $showsDeveloperSignIn) { DeveloperSignInView(session: session) }
        .sheet(isPresented: $showsCountries) { CountryPicker(region: $region) }
        .onChange(of: region) { national = PhoneNumber.formatted(national, region: region) }
        .haptic(.fail, trigger: refusals)
    }

    private func content(homeIndicator: CGFloat) -> some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            SetupGlow()
            VStack(spacing: 0) {
                Lockup()
                    .padding(.top, 20)
                    .contentShape(.rect)
                    .onLongPressGesture(minimumDuration: 2) {
                        developerMode = true
                        showsDeveloperSignIn = true
                    }
                // Goodhour's messages scroll above the panel only when they do not fit (the largest text sizes, or the
                // keyboard up on a small phone), and stay scrolled to the newest.
                GeometryReader { proxy in
                    ScrollView {
                        // Full width, so the bubbles sit on the left like received texts.
                        thread
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(maxWidth: column)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: proxy.size.height, alignment: .bottom)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
                    .defaultScrollAnchor(.bottom)
                    .defaultScrollAnchor(.bottom, for: .sizeChanges)
                    // At once, not interactively: the panel follows the keyboard's posted frames, which an
                    // interactive drag does not post while it moves.
                    .scrollDismissesKeyboard(.immediately)
                }
                // The panel is outside the scroll view, `keyboardGap` above the keyboard's visible top (or the home
                // indicator) on every step, with or without the suggestion or autofill bar.
                panel
                    .frame(maxWidth: column)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                    .padding(.bottom, keyboard.overlap > 0 ? keyboard.overlap + keyboardGap : homeIndicator + keyboardGap)
                    .opacity(panelShown ? 1 : 0)
                    .offset(y: panelShown || motionReduced ? 0 : 24)
                    .allowsHitTesting(panelShown)
                    .animation(.spring(duration: 0.45, bounce: 0.15), value: panelShown)
            }
            .padding(.horizontal, 10)
            // The bottom is ours: the panel pads itself off the keyboard's real top.
            .ignoresSafeArea(.container, edges: .bottom)
        }
    }

    private var thread: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 0)
            Label {
                Text("Goodhour")
            } icon: {
                HourMark().frame(width: 14, height: 14)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondaryText)
            .accessibilityHidden(true)
            .padding(.leading, 2)
            message("Hi. I'm Goodhour. I write your dating chats, you go on the dates.", .hello, after: nil)
            message("What's your number? I'll text you a code.", .askNumber, after: .hello)
            if let sentNumber {
                SentMessage(text: shown(sentNumber)).transition(sentTransition)
            }
            if asksInvite || sentInvite != nil {
                message("I don't know this number yet. What's your invite code?", .askInvite, after: nil)
            }
            if let sentInvite {
                SentMessage(text: sentInvite).transition(sentTransition)
            }
            if codeSent {
                message("Sent. It's 6 digits.", .codeSent, after: nil)
            }
        }
        .animation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.15), value: codeSent)
        .animation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.15), value: asksInvite)
    }

    /// One of Goodhour's lines: typing dots, then the line. It comes once the line `after` it has arrived (nil: at
    /// once), and the next waits for it.
    @ViewBuilder private func message(_ text: String, _ line: Line, after: Line?) -> some View {
        if after.map({ arrived.contains($0) }) ?? true || motionReduced {
            GoodhourMessage(text: text, start: line != .hello || !held) {
                arrived.insert(line)
                // The first time only: after that, focus moves with the step, so the keyboard never drops.
                if line == lastLine && focus == nil { focus = step }
            }
            .transition(.identity)
        }
    }

    /// The user's text rises into place, as setup's sent answers do.
    private var sentTransition: AnyTransition {
        motionReduced
            ? .opacity
            : .offset(y: 40).combined(with: .scale(scale: 0.85, anchor: .bottomTrailing)).combined(with: .opacity)
    }

    // MARK: - The panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Every step's field stays in the panel, the others folded away, so focus moves from one field to the
            // next and the keyboard stays up: a focused field taken out drops the keyboard, and it comes back up
            // for the next.
            VStack(spacing: 0) {
                numberStep.folded(step != .number)
                inviteStep.folded(step != .invite)
                codeStep(sentNumber ?? "").folded(step != .code)
            }
            if let error {
                PlainError(text: error.text, details: error.details).transition(.opacity)
            }
        }
        .padding(.top, 8)
        .setupPanel()
    }

    private var numberStep: some View {
        VStack(spacing: 12) {
            phoneField
            Button(isWorking ? "Sending…" : "Send code") {
                SetupHaptics.proceed()
                Task { await sendCode() }
            }
            .buttonStyle(PrimaryCapsuleStyle(filled: !national.isEmpty))
            .disabled(national.isEmpty || isWorking)
        }
    }

    private var inviteStep: some View {
        VStack(spacing: 12) {
            TextField("Invite code", text: $invite, prompt: Text("K7QX-M2PA").foregroundStyle(.secondaryText))
                .font(.title3.monospacedDigit())
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .focused($focus, equals: .invite)
                .submitLabel(.send)
                .onSubmit { Task { await sendCode() } }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .background(fieldBackground, in: .rect(cornerRadius: 12))
            Button(isWorking ? "Sending…" : "Send code") {
                SetupHaptics.proceed()
                Task { await sendCode() }
            }
            .buttonStyle(PrimaryCapsuleStyle(filled: !invite.isEmpty))
            .disabled(invite.isEmpty || isWorking)
            HStack {
                Spacer()
                wrongNumber
            }
        }
    }

    /// The country's flag and dialing code, which opens the country list, then the number on its own. A pasted or
    /// autofilled "+44 7700 900123" picks the country itself.
    private var phoneField: some View {
        AdaptiveStack(spacing: 8) {
            Button {
                SetupHaptics.choice()
                showsCountries = true
            } label: {
                Text("\(PhoneNumber.flag(region)) +\(PhoneNumber.codes[region] ?? "")")
                    .font(.title3.monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(minHeight: 52)
                    .background(fieldBackground, in: .rect(cornerRadius: 12))
            }
            .accessibilityLabel("Country: \(PhoneNumber.name(region)), plus \(PhoneNumber.codes[region] ?? "")")
            .accessibilityHint("Opens the list of countries")
            TextField("Phone number", text: $national, prompt: Text(region == "US" || region == "CA"
                ? "415 555 0100" : "Number").foregroundStyle(.secondaryText))
                .font(.title3.monospacedDigit())
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .focused($focus, equals: .number)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .background(fieldBackground, in: .rect(cornerRadius: 12))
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

    /// Six boxes over one hidden field, so autofill from Messages, paste and VoiceOver all work on a plain text field.
    /// The sixth digit signs in.
    private func codeStep(_ number: String) -> some View {
        VStack(spacing: 10) {
            CodeBoxes(code: code, focused: focus == .code, working: isWorking)
                .overlay {
                    TextField("Your Goodhour code", text: $code, prompt: Text(""))
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .focused($focus, equals: .code)
                        // The field takes the taps and the typing; the boxes show it.
                        .foregroundStyle(.clear)
                        .tint(.clear)
                        .accessibilityHint("Six digits. The sixth signs you in.")
                }
                .onChange(of: code) { _, typed in
                    let digits = String(typed.filter(\.isNumber).prefix(6))
                    if digits != typed { code = digits }
                    if digits.count > 0 && error != nil { withAnimation(.snappy) { error = nil } }
                    if digits.count == 6 && !isWorking {
                        SetupHaptics.proceed()
                        Task { await signIn(number) }
                    } else if digits.count > 0 {
                        SetupHaptics.choice()
                    }
                }
            HStack(spacing: 0) {
                resendButton(number)
                Spacer()
                wrongNumber
            }
        }
    }

    private func resendButton(_ number: String) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let wait = Int(codeSentAt.addingTimeInterval(resendWait).timeIntervalSince(context.date).rounded(.up))
            Button {
                SetupHaptics.choice()
                Task { await sendCode(to: number) }
            } label: {
                // Tabular figures, so the countdown does not jitter as it ticks.
                Text(wait > 0 ? "New code in \(wait) s" : "Send a new code").monospacedDigit()
                    .frame(minHeight: 44)
            }
            .disabled(wait > 0 || isWorking)
            .foregroundStyle(wait > 0 ? Color.secondaryText : Color.primary)
        }
        .font(.subheadline)
    }

    /// Back to the number, from the invite or the code.
    private var wrongNumber: some View {
        Button {
            SetupHaptics.choice()
            withAnimation(reveal) {
                sentNumber = nil
                sentInvite = nil
                codeSent = false
                asksInvite = false
                invite = ""
                code = ""
                error = nil
                arrived.remove(.askInvite)
                arrived.remove(.codeSent)
            }
            focus = .number
        } label: {
            Text("Wrong number?").frame(minHeight: 44)
        }
        .font(.subheadline)
        .foregroundStyle(Color.primary)
    }

    /// Fields on the glass: the grey prompt keeps 4.5:1 on it, which it would not on `tertiarySystemFill`.
    private var fieldBackground: Color { Color(uiColor: .secondarySystemBackground) }

    /// An E.164 number as the user typed it: "+1 415 555 0100".
    private func shown(_ number: String) -> String {
        guard let split = PhoneNumber.split(number, near: region),
              let code = PhoneNumber.codes[split.region] else { return number }
        return "+\(code) \(PhoneNumber.formatted(split.national, region: split.region))"
    }

    /// How steps come and go: a short, critically damped spring, or a plain fade with Reduce Motion.
    private var reveal: Animation { motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0) }

    // MARK: - Server

    /// Sends a code to `number` (E.164), or to the number typed when nil.
    private func sendCode(to number: String? = nil) async {
        guard let number = number ?? sentNumber ?? Session.e164(PhoneNumber.e164(region: region, national: national))
        else {
            withAnimation(reveal) {
                error = Refusal(text: "That number looks too short or too long. Check it and its country.")
            }
            return
        }
        let inviteSent = asksInvite ? invite.trimmingCharacters(in: .whitespaces) : nil
        isWorking = true
        defer { isWorking = false }
        do {
            try await session.requestCode(phone: number, inviteCode: inviteSent)
            withAnimation(reveal) {
                sentNumber = number
                if let inviteSent, !inviteSent.isEmpty {
                    sentInvite = inviteSent
                    asksInvite = false
                }
                codeSent = true
                codeSentAt = .now
                code = ""
                error = nil
            }
            // Straight from the field before, so the keyboard only changes to digits.
            focus = .code
        } catch {
            let asksForInvite = (error as? APIError)?.status == 403 && !asksInvite
            let shown = refusal(for: error, [
                403: "That invite code didn't work. It may be mistyped or already used.",
                422: "That number looks too short or too long. Check it and its country.",
                429: "Too many codes went to this number. Try again in an hour.",
                503: "Goodhour couldn't text you just now. Try again in a minute.",
            ])
            withAnimation(reveal) {
                if asksForInvite {
                    // Not an error: Goodhour asks for the invite code in the thread.
                    sentNumber = number
                    asksInvite = true
                    self.error = nil
                } else {
                    self.error = shown
                }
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
            let shown = refusal(for: error, [
                401: "That code isn't right. Check the text and try again.",
                410: "That code has expired. Ask for a new one below.",
                429: "Too many tries with this code. Ask for a new one below.",
                403: "That invite code was just used for another account. Ask for a new one.",
            ])
            withAnimation(reveal) {
                self.error = shown
                code = ""
            }
            focus = .code
        }
    }

    private func refusal(for error: Error, _ byStatus: [Int: String]) -> Refusal {
        let text = (error as? APIError).flatMap { byStatus[$0.status] }
            ?? "Goodhour couldn't be reached. Check your connection and try again."
        return Refusal(text: text, details: errorDetails(error))
    }
}

extension View {
    /// A step of the sign-in panel that is not showing: folded to no height, hidden and out of reach, but still there,
    /// so focus can move into its field without the keyboard going down first.
    fileprivate func folded(_ folded: Bool) -> some View {
        frame(height: folded ? 0 : nil, alignment: .top)
            .clipped()
            .opacity(folded ? 0 : 1)
            .allowsHitTesting(!folded)
            .accessibilityHidden(folded)
    }
}

/// The six code boxes: a digit in each box typed so far, and a ring on the next one while the field has focus.
private struct CodeBoxes: View {
    let code: String
    let focused: Bool
    let working: Bool

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<6, id: \.self) { index in
                let digit = index < code.count ? String(Array(code)[index]) : ""
                let next = focused && !working && index == min(code.count, 5)
                Text(digit)
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.primary, lineWidth: next ? 2 : 0)
                    }
                    .opacity(working ? 0.6 : 1)
                    .animation(.snappy(duration: 0.15), value: next)
            }
        }
        .accessibilityHidden(true)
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
