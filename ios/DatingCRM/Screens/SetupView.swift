import AuthenticationServices
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Setup (ADR 0001, docs/modules/setup.md): one page per question under a fixed hour ring that draws as the user
/// goes, read like a text thread. Each page opens with Goodhour's message (typing dots, then the whole line), then the
/// question; the answers and Continue share one glass panel at the bottom. Continue sends the answer as a text, and
/// the thread moves up to the next page. Every choice saves at once, so Skip, Back and Finish later lose
/// nothing. Right after a new account's first sign-in every page shows; Today's Finish setup opens only what is left,
/// or the one step tapped.
struct SetupView: View {
    let client: APIClient
    /// Whether this is the new account's first run, straight after sign-in.
    var firstRun = false
    /// Opens on this page (a row tapped on Today's Finish setup card).
    var start: SetupPage?
    let finish: () -> Void

    @State private var model: SetupModel
    @State private var pages: [SetupPage]?
    @State private var index = 0
    @State private var forward = true
    /// Taps so far, anywhere on setup: each drifts the glow behind the panel to its next pose.
    @State private var taps = 0
    @State private var loadError: String?
    @Environment(\.motionReduced) private var motionReducedAbove
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `MotionReducedReader` sits on this view's own body, so read Reduce Motion here as well: the first run is shown
    /// outside the tabs, which set it for the rest of the app.
    private var motionReduced: Bool { motionReducedAbove || reduceMotion }

    init(client: APIClient, firstRun: Bool = false, start: SetupPage? = nil, finish: @escaping () -> Void) {
        self.client = client
        self.firstRun = firstRun
        self.start = start
        self.finish = finish
        _model = State(initialValue: SetupModel(client: client))
    }

    private var page: SetupPage? { pages.flatMap { $0.indices.contains(index) ? $0[index] : nil } }
    /// Pages with a question: every page but `done`.
    private var questionCount: Int { (pages?.count ?? 1) - 1 }

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            SetupGlow(step: taps)
            if let page {
                VStack(spacing: 0) {
                    topBar(page)
                    hero(page)
                    // The page's own part slides; the bar and the ring above stay put.
                    ZStack(alignment: .bottom) {
                        SetupPageView(model: model, page: page, greets: firstRun && index == 0) {
                            next()
                        } finishLater: {
                            SetupHaptics.proceed()
                            // The guesses on the voice page are what the user saw, so they count as kept.
                            if page == .voice { Task { await model.keepGuesses() } }
                            finish()
                        }
                        .id(page)
                        .transition(slide)
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .padding(.horizontal, 10)
            } else if let loadError {
                VStack(spacing: 16) {
                    Text(loadError).multilineTextAlignment(.center).foregroundStyle(.secondaryText)
                    Button("Try again") { Task { await load() } }.buttonStyle(.secondaryCapsule).frame(maxWidth: 200)
                    Button("Finish later", action: finish).foregroundStyle(.secondaryText)
                }
                .padding(32)
            } else {
                ProgressView()
            }
        }
        // Every tap (a choice, Continue, Skip, Back) moves the glow; alongside the tap, never instead of it.
        .simultaneousGesture(TapGesture().onEnded { taps += 1 })
        // The app's root look, which setup is shown outside of.
        .tint(.primary)
        .modifier(MotionReducedReader())
        .task { await load() }
    }

    /// Forward, the page moves up and away as a text thread scrolls, and the next comes up from below; Back reverses it.
    /// The old page fades out fast and moves only a little, so it is gone before it reaches the ring or meets the new
    /// page's text.
    private var slide: AnyTransition {
        motionReduced
            // The old page goes at once and the new one fades in, so the two never show in the same place.
            ? .asymmetric(insertion: .opacity, removal: .identity)
            : .asymmetric(
                insertion: .offset(y: forward ? 60 : -60)
                    .combined(with: .opacity.animation(.easeIn(duration: 0.25).delay(0.12))),
                removal: .offset(y: forward ? -40 : 40)
                    .combined(with: .opacity.animation(.easeOut(duration: 0.12))))
    }

    private func topBar(_ page: SetupPage) -> some View {
        HStack {
            Button {
                SetupHaptics.choice()
                go(to: index - 1)
            } label: {
                Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
            }
            .opacity(index > 0 && page != .done ? 1 : 0)
            .disabled(index == 0 || page == .done)
            .accessibilityLabel("Back")
            Spacer()
            if page != .done {
                Button("Skip") {
                    SetupHaptics.proceed()
                    go(to: index + 1)
                }
                .foregroundStyle(.secondaryText)
                .frame(minHeight: 44)
                .accessibilityHint("Skips this step. It stays under You.")
            }
        }
        .padding(.horizontal, 6)
    }

    /// The hour ring with "2 of 6" under it. The ring draws a segment per page passed, and closes on `done`.
    private func hero(_ page: SetupPage) -> some View {
        let progress = page == .done ? 1 : Double(index) / Double(max(questionCount, 1))
        return VStack(spacing: 8) {
            ProgressMark(progress: progress)
                .frame(width: page == .done ? 84 : 58, height: page == .done ? 84 : 58)
            if page != .done {
                Text("\(index + 1) of \(questionCount)")
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondaryText)
                    .contentTransition(.numericText(value: Double(index)))
            }
        }
        .padding(.top, 8)
        .animation(motionReduced ? nil : .easeInOut(duration: 0.6), value: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(page == .done ? "Setup done" : "Step \(index + 1) of \(questionCount)")
    }

    private func next() {
        guard let page else { return }
        if page == .done {
            finish()
            return
        }
        Task {
            // Keeping what is shown is a choice too, so these steps count as done.
            if page == .autonomy { await model.saveAutonomy() }
            if page == .voice { await model.keepGuesses() }
            if page == .swipeLayout, model.swipeLayout == nil { await model.chooseLayout(model.shownLayout) }
        }
        go(to: index + 1)
    }

    private func go(to target: Int) {
        guard let pages, pages.indices.contains(target) else { return }
        forward = target > index
        model.error = nil
        withAnimation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.12)) {
            index = target
        }
        if pages[target] == .done {
            Task { await model.refreshSteps() }
        }
    }

    private func load() async {
        do {
            try await model.load()
            var start = start
            #if DEBUG
            // `DCRM_SETUP=voice` opens setup on that step's page, for scripted simulator checks (see `Session.init`).
            if let step = ProcessInfo.processInfo.environment["DCRM_SETUP"].flatMap(SetupStep.Step.init(rawValue:)) {
                start = SetupPage.allCases.first { $0.step == step }
            }
            #endif
            let pages = SetupPage.pages(
                steps: model.steps, firstRun: firstRun, pastChatsAvailable: model.pastChatsAvailable,
                hasPastChats: !model.pastChats.isEmpty, start: start)
            if pages == [.done] {  // done meanwhile, on another device
                finish()
                return
            }
            self.pages = pages
            loadError = nil
        } catch {
            loadError = "Setup did not load. Check your connection, then try again."
        }
    }
}

/// One page below the ring: Goodhour's message and the question, then the glass panel with the answers, Continue and
/// Finish later. Continue with an answer turns it into a sent text before the next page comes.
private struct SetupPageView: View {
    @Bindable var model: SetupModel
    let page: SetupPage
    /// The very first page of a new account: Goodhour introduces itself.
    let greets: Bool
    let next: () -> Void
    let finishLater: () -> Void

    @State private var lineTyped = false
    /// The answer, sent as texts, while the page waits to move on. The panel hides meanwhile.
    @State private var sent: [String]?
    @Environment(\.motionReduced) private var motionReduced
    /// True while the splash or the welcome covers the app: Goodhour's first line waits for it to go.
    @Environment(\.tourHeld) private var held

    var body: some View {
        // Scrolls only when the page does not fit (the largest text sizes), so Continue can always be reached; it
        // otherwise sits at the bottom as before.
        GeometryReader { proxy in
            ScrollView {
                thread
                    .frame(minHeight: proxy.size.height, alignment: .bottom)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var panelShown: Bool { sent == nil && (lineTyped || motionReduced) }

    private var thread: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("Goodhour")
                } icon: {
                    HourMark().frame(width: 14, height: 14)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondaryText)
                .accessibilityHidden(true)
                GoodhourMessage(text: line, start: !held) { lineTyped = true }
            }
            if let question {
                TypedText(text: question, start: lineTyped)
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 2)
            }
            panel
                .opacity(panelShown ? 1 : 0)
                .offset(y: panelShown || motionReduced ? 0 : 24)
                .animation(.spring(duration: 0.45, bounce: 0.15), value: lineTyped)
                // Gone fast on Continue, before the sent texts fade in over its place.
                .animation(.easeOut(duration: 0.1), value: sent == nil)
                .allowsHitTesting(sent == nil)
                // The sent texts take the panel's place, over it, so nothing above moves when they come.
                .overlay(alignment: .topTrailing) {
                    if let sent {
                        VStack(alignment: .trailing, spacing: 3) {
                            ForEach(sent, id: \.self) { SentMessage(text: $0) }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .transition(motionReduced
                            ? .opacity.animation(.easeIn(duration: 0.2).delay(0.1))
                            : .offset(y: 40).combined(with: .scale(scale: 0.85, anchor: .bottomTrailing))
                                .combined(with: .opacity.animation(.easeIn(duration: 0.2).delay(0.1))))
                    }
                }
        }
        .padding(.bottom, 4)
        // The panel growing or shrinking (a past chat confirmed) moves the thread above it with the same spring, not
        // in one frame.
        .animation(.snappy, value: model.pastChats)
    }

    /// Whether the page has an answer, which fills Continue. Autonomy always has one: the levels shown are kept.
    private var answered: Bool {
        switch page {
        case .preferences:
            model.lookingFor != nil || !model.ownWords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .pastChats: model.confirmedCount > 0
        case .voice: !model.answered.isEmpty || model.guesses.contains(where: \.kept)
        case .autonomy: true
        case .swipeLayout: model.swipeLayout != nil
        case .datingApps: model.apps.contains { $0.state == .connected || $0.state == .copilotOnly }
        case .calendar: model.calendarConnected
        case .done: true
        }
    }

    /// The answer in the user's words, as the texts Continue sends. Empty without an answer: Continue just moves on.
    private var reply: [String] {
        guard answered else { return [] }
        switch page {
        case .preferences:
            let chosen = SetupModel.lookingFor.first { $0.wish == model.lookingFor }?.title
            let own = model.ownWords.trimmingCharacters(in: .whitespacesAndNewlines)
            return [chosen, own.isEmpty ? nil : own].compactMap(\.self)
        case .pastChats:
            let count = model.confirmedCount
            return [count == 1 ? "Here's one of my chats" : "Here are \(count) of my chats"]
        case .voice where !model.guesses.isEmpty:
            let fixed = model.guesses.count(where: \.changed)
            return [fixed == 0 ? "That's me" : "Mostly. Fixed \(fixed)"]
        case .voice:
            // Count what was answered on this page: a replay starts with every question answered.
            let count = model.answeredHere.count(where: { model.answered[$0] != nil })
            let total = model.tapQuestions.count
            if count == 0 { return ["Kept my answers"] }
            return [count == total ? "Answered them all" : "Answered \(count) of \(total)"]
        case .autonomy:
            return [AutonomySections.jobs.map { job in
                let level = model.autonomy[job.key] ?? .off
                // The segment's own word, so the text matches what was tapped.
                return "\(job.title): \(level == .fullAutopilot ? "Full" : level.title)"
            }.joined(separator: "\n")]
        case .swipeLayout:
            return [model.shownLayout.title]
        case .datingApps:
            let names = model.apps.filter { $0.state == .connected || $0.state == .copilotOnly }.map(\.app.capitalized)
            return ["Connected \(names.formatted(.list(type: .and)))"]
        case .calendar:
            return ["Connected my calendar"]
        case .done:
            return []
        }
    }

    /// Continue: with an answer, it becomes a sent text in the panel's place, then the page moves on.
    private func proceed() {
        guard sent == nil else { return }
        SetupHaptics.proceed()
        if page == .done { HourRing.play() }
        let reply = reply
        guard !reply.isEmpty else {
            next()
            return
        }
        // With motion reduced the text still shows, faded in, so the thread reads the same.
        withAnimation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.2)) { sent = reply }
        Task {
            try? await Task.sleep(for: .milliseconds(motionReduced ? 700 : 800))
            next()
        }
    }

    /// Goodhour's line, in its voice: short, warm, exact.
    private var line: String {
        switch page {
        case .preferences:
            greets
                ? "You're in. I write drafts in your voice, as much or as little as you want. A few quick questions first."
                : "Welcome back. Just a few things left."
        case .pastChats:
            "Show me how you text: a few chats that went well, and a few that didn't."
        case .voice:
            // One line either way: it types before the chats are read, and the read can fail.
            "Now, how you text. Tap what fits, or say it your way."
        case .autonomy:
            model.pastChats.contains { $0.outcome == .date || $0.outcome == .number }
                ? "Thanks. I'll learn most from the chats that led somewhere."
                : "Now, how much should I do without asking?"
        case .swipeLayout:
            "I sort every profile first. Do you want to swipe through my calls, or check them all at once?"
        case .datingApps:
            "Connect your dating app so I can sync your matches and send from here."
        case .calendar:
            "Last one. With your calendar, every time I offer a match is held, so two dates never share an evening."
        case .done:
            "That's everything for now. Here's where you are."
        }
    }

    private var question: String? {
        switch page {
        case .preferences: "What are you looking for?"
        case .pastChats: nil
        case .voice: model.guesses.isEmpty ? "How do you text?" : "Is this you?"
        case .autonomy: "How much should I do on my own?"
        case .swipeLayout: "How do you want to swipe?"
        case .datingApps: "Connect your dating apps"
        case .calendar: "Connect Google Calendar?"
        case .done: "You're set"
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .padding(.top, 8)
            }
            Button(page == .done ? "Go to Today" : "Continue", action: proceed)
                .buttonStyle(PrimaryCapsuleStyle(filled: answered))
            .padding(.top, 12)
            if page != .done {
                Button("Finish later", action: finishLater)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .padding(.top, 2)
                    .accessibilityHint("Saves what you chose and opens Today. The rest waits there.")
            }
        }
        .setupPanel()
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .preferences: PreferencesStep(model: model)
        case .pastChats: PastChatsStep(model: model)
        case .voice: VoiceStep(model: model)
        case .autonomy: AutonomyStep(model: model)
        case .swipeLayout: SwipeLayoutStep(model: model)
        case .datingApps: DatingAppsStep(model: model)
        case .calendar: CalendarStep(model: model)
        case .done: DoneSummary(model: model)
        }
    }
}

// MARK: - Steps

private struct PreferencesStep: View {
    @Bindable var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(SetupModel.lookingFor) { choice in
                ChoiceRow(title: choice.title, detail: choice.detail, selected: model.lookingFor == choice.wish) {
                    model.chooseLookingFor(choice.wish)
                }
                Divider()
            }
            TextField("Anything else, in your own words", text: $model.ownWords, axis: .vertical)
                .lineLimit(1...4)
                .padding(.vertical, 12)
                .frame(minHeight: 44)
        }
        .autosave(model.preferences, saved: model.savedPreferences ?? model.preferences) { await model.savePreferences($0) }
    }
}

/// Voice: with past chats imported, Claude reads them and the panel lists how the user texts, each line with the
/// message that shows it, to keep, untick or change. Whatever the chats can't show, or everything without chats, is
/// asked with tap answers, one question at a time.
private struct VoiceStep: View {
    @Bindable var model: SetupModel

    var body: some View {
        if let voice = model.voice {
            // At large text sizes the panel scrolls inside itself, and the question above stays on screen.
            ViewThatFits(in: .vertical) {
                list(voice)
                ScrollView { list(voice) }.frame(maxHeight: 360)
            }
            .scrollDismissesKeyboard(.immediately)
            .task { await model.readChats() }
            .animation(.snappy(duration: 0.3), value: model.readingChats)
            .autosave(model.answered, saved: model.voice?.answers ?? model.answered) { await model.saveAnswers($0) }
        } else {
            Text("Your questions didn't load. Skip this one: it stays under You.")
                .foregroundStyle(.secondaryText)
                .padding(.vertical, 12)
        }
    }
}

extension VoiceStep {
    private func list(_ voice: Voice) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.readingChats {
                ReadingChats()
            } else {
                ForEach($model.guesses) { $guess in
                    GuessRow(guess: $guess, choices: voice.choices?[guess.question])
                    Divider()
                }
                TapQuestions(model: model, questions: model.tapQuestions, choices: voice.choices ?? [:])
            }
        }
        .padding(.vertical, 6)
    }
}

/// The guesses' shape while Claude reads the chats.
private struct ReadingChats: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach([180, 150, 200] as [CGFloat], id: \.self) { width in
                HStack(alignment: .top, spacing: 12) {
                    Circle().fill(.skeleton).frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 7) {
                        SkeletonBar(width: width, height: 15)
                        SkeletonBar(width: width + 40, height: 11)
                    }
                }
            }
        }
        .padding(.vertical, 12)
        .skeleton()
        .accessibilityLabel("Reading your chats")
    }
}

/// One guess: a check to keep it, the answer, the user's own message that shows it, and Change for tap answers.
private struct GuessRow: View {
    @Binding var guess: SetupModel.Guess
    let choices: VoiceChoices?

    @State private var changing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    SetupHaptics.choice()
                    guess.kept.toggle()
                } label: {
                    Image(systemName: guess.kept ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(guess.kept ? Color.primary : Color.secondaryText)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(minWidth: 26, minHeight: 44, alignment: .top)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(guess.answer)
                .accessibilityValue(guess.kept ? "Kept" : "Left out")
                .accessibilityHint("Keeps or leaves out this line about how you text.")
                VStack(alignment: .leading, spacing: 3) {
                    Text(guess.answer)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(guess.kept ? Color.primary : Color.secondaryText)
                        .strikethrough(!guess.kept, color: .secondaryText)
                    if !guess.quote.isEmpty {
                        Text("\u{201C}\(guess.quote)\u{201D}")
                            .font(.system(.subheadline, design: .serif))
                            .foregroundStyle(.secondaryText)
                            .lineLimit(2)
                            .accessibilityLabel("From your chats: \(guess.quote)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 1)
                if choices != nil {
                    Button(changing ? "Done" : "Change") {
                        SetupHaptics.choice()
                        withAnimation(.snappy(duration: 0.3)) { changing.toggle() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accent)
                    .frame(minHeight: 44, alignment: .top)
                    .accessibilityLabel(changing ? "Done changing" : "Change \(guess.answer)")
                }
            }
            if changing, let choices {
                ChipQuestion(
                    choices: choices,
                    answer: Binding(get: { guess.answer }, set: { guess.answer = $0; guess.kept = true }),
                    label: guess.question)
                    .padding(.leading, 34)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.top, 8)
    }
}

/// The questions with tap answers, one at a time. A pick-one answer moves on by itself; Back and Next move by hand.
private struct TapQuestions: View {
    @Bindable var model: SetupModel
    let questions: [String]
    let choices: [String: VoiceChoices]

    @State private var index = 0

    var body: some View {
        if questions.indices.contains(index) {
            let question = questions[index]
            VStack(alignment: .leading, spacing: 10) {
                if questions.count > 1 {
                    Text("Question \(index + 1) of \(questions.count)")
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondaryText)
                }
                Text(question)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let choice = choices[question] {
                    ChipQuestion(choices: choice, answer: answer(question), label: question) { advance() }
                } else {
                    GrowingField(label: question, prompt: "Your answer", text: answer(question))
                }
                if questions.count > 1 {
                    HStack {
                        Button("Back") { move(-1) }.disabled(index == 0).opacity(index == 0 ? 0 : 1)
                        Spacer()
                        Button("Next") { move(1) }
                            .disabled(index == questions.count - 1)
                            .opacity(index == questions.count - 1 ? 0 : 1)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondaryText)
                    .frame(minHeight: 44)
                }
            }
            .padding(.top, 12)
            .id(question)
            // The old question goes at once and the new one fades in, so the two never show on top of each other.
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }
    }

    private func answer(_ question: String) -> Binding<String> {
        Binding(get: { model.answers[question] ?? "" }, set: {
            model.answers[question] = $0
            model.answeredHere.insert(question)
        })
    }

    private func move(_ step: Int) {
        SetupHaptics.choice()
        withAnimation(.snappy(duration: 0.3)) { index = min(max(index + step, 0), questions.count - 1) }
    }

    /// After a first pick-one answer, the next question comes a moment later, so the pick is seen first. Changing a
    /// pick stays on the question.
    private func advance() {
        guard index < questions.count - 1 else { return }
        let from = index
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard index == from else { return }
            withAnimation(.snappy(duration: 0.3)) { index += 1 }
        }
    }
}

/// A question's tap answers as chips, and "My own words" for a typed answer. Pick-one replaces the pick; pick-any
/// adds to it, keeping any own words. `picked` runs after a pick-one choice on a question that had no answer.
private struct ChipQuestion: View {
    let choices: VoiceChoices
    @Binding var answer: String
    let label: String
    var picked: () -> Void = {}

    @State private var typing = false
    @FocusState private var focused: Bool

    var body: some View {
        let current = SetupModel.picked(answer, from: choices.options)
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 7) {
                ForEach(choices.options, id: \.self) { option in
                    let on = current.options.contains(option)
                    Button {
                        SetupHaptics.choice()
                        toggle(option, in: current)
                    } label: {
                        Text(option)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(on ? Color(uiColor: .systemBackground) : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .frame(minHeight: 40)
                            .background(on ? Color.primary : Color(uiColor: .tertiarySystemFill), in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Button {
                    SetupHaptics.choice()
                    typing = true
                    focused = true
                } label: {
                    Label("My own words", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondaryText)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .overlay(Capsule().strokeBorder(Color.secondaryText.opacity(0.5), lineWidth: 1))
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .opacity(typing || !current.own.isEmpty ? 0 : 1)
            }
            if typing || !current.own.isEmpty {
                TextField(
                    "\(label), in your own words",
                    text: Binding(
                        get: { current.own },
                        set: { typed in
                            // Return is Done: a vertical field would type a newline.
                            if typed.contains("\n") { focused = false }
                            let own = typed.replacingOccurrences(of: "\n", with: " ")
                            answer = SetupModel.answer(picking: current.options, from: choices.options, own: own)
                        }),
                    prompt: Text("In your own words").foregroundStyle(.secondaryText),
                    axis: .vertical)
                    .submitLabel(.done)
                    .focused($focused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 20))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(choices.multi ? "\(label). Pick any." : label)
    }

    private func toggle(_ option: String, in current: (options: [String], own: String)) {
        let first = answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard choices.multi else {
            // Pick one: the chip is the whole answer, so it replaces a typed one too.
            let on = current.options == [option] && current.own.isEmpty
            typing = false
            answer = on ? "" : option
            if !on, first { picked() }
            return
        }
        var options = current.options
        if options.contains(option) {
            options.removeAll { $0 == option }
        } else {
            options.append(option)
        }
        answer = SetupModel.answer(picking: options, from: choices.options, own: current.own)
    }
}

/// The two Swipe layouts side by side, each with a moving preview of what it looks like. At accessibility text sizes
/// the tiles would not fit beside each other, so they become plain answers.
private struct SwipeLayoutStep: View {
    @Bindable var model: SetupModel

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if size.isAccessibilitySize {
            ForEach(SwipeLayout.allCases) { layout in
                ChoiceRow(title: layout.title, detail: layout.summary, selected: model.swipeLayout == layout) {
                    Task { await model.chooseLayout(layout) }
                }
                if layout != SwipeLayout.allCases.last { Divider() }
            }
        } else {
            EqualTiles(spacing: 10) {
                ForEach(SwipeLayout.allCases) { layout in
                    SwipeLayoutChoice(layout: layout, selected: model.swipeLayout == layout) {
                        Task { await model.chooseLayout(layout) }
                    }
                }
            }
            .padding(.vertical, 10)
        }
    }
}

private struct AutonomyStep: View {
    @Bindable var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(AutonomySections.jobs, id: \.key) { job in
                let level = model.autonomy[job.key] ?? .off
                VStack(alignment: .leading, spacing: 6) {
                    Text(job.title).font(.subheadline.weight(.semibold))
                    SegmentedChoice(
                        options: AutonomyLevel.allCases,
                        title: { $0 == .fullAutopilot ? "Full" : $0.title },
                        selection: Binding(get: { level }, set: { model.chooseAutonomy($0, job: job.key) }),
                        label: job.title)
                    // As tall as the longest summary, so changing a level never moves the page.
                    ZStack(alignment: .topLeading) {
                        ForEach(AutonomyLevel.allCases) { Text($0.summary).hidden() }
                        Text(level.summary).contentTransition(.opacity)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 10)
            }
            Text("You can change these any time under You.")
                .font(.footnote)
                .foregroundStyle(.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
        }
    }
}

private struct PastChatsStep: View {
    @Bindable var model: SetupModel

    @State private var picked: [PhotosPickerItem] = []
    @State private var connecting = false
    @State private var pasting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let importing = model.importing {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(importing).foregroundStyle(.secondaryText)
                }
                .frame(maxWidth: .infinity, minHeight: 88)
            } else {
                HStack(spacing: 8) {
                    Button {
                        SetupHaptics.choice()
                        if let app = model.connectedApp {
                            Task { await model.importFromApp(app) }
                        } else {
                            connecting = true
                        }
                    } label: {
                        SourceTile(symbol: "bubble.left.and.bubble.right", title: "Dating app", detail: "Tinder or Hinge, both sides")
                    }
                    PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .screenshots) {
                        SourceTile(symbol: "iphone", title: "Screenshots", detail: "iMessage or any app")
                    }
                    .simultaneousGesture(TapGesture().onEnded { SetupHaptics.choice() })
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
                Button("Paste text or a WhatsApp export instead") { pasting = true }
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            if let chat = model.unconfirmed {
                OutcomeCard(chat: chat) { outcome in Task { await model.setOutcome(outcome, for: chat) } }
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
            if model.confirmedCount > 0 {
                Label(
                    model.confirmedCount == 1 ? "1 chat confirmed" : "\(model.confirmedCount) chats confirmed",
                    systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                    .frame(minHeight: 32)
            }
        }
        .animation(.snappy, value: model.pastChats)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task {
                var jpegs: [Data] = []
                for item in items {
                    // Re-encoded as JPEG: the library may hold HEIC, which the server does not take.
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) {
                        jpegs.append(jpeg)
                    }
                }
                if !jpegs.isEmpty { await model.importScreenshots(jpegs) }
            }
        }
        .sheet(isPresented: $connecting) {
            ConnectAppSheet(client: model.client, app: "tinder") {
                Task {
                    await model.reloadApps()
                    if let app = model.connectedApp { await model.importFromApp(app) }
                }
            }
        }
        .sheet(isPresented: $pasting) {
            PasteChatSheet { text, myName in Task { await model.importText(text, myName: myName) } }
        }
    }
}

/// A source of past chats: an icon, a name and where it reads from.
private struct SourceTile: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: symbol).font(.title3).padding(.bottom, 4)
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .padding(12)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.1)))
        .contentShape(.rect)
    }
}

/// The newest chat Goodhour labelled: its name, the line the guess rests on, and the four outcomes, the guess
/// outlined. Tapping the guess confirms it; tapping another changes it. The user's label is what drafts learn from.
private struct OutcomeCard: View {
    let chat: PastChat
    let choose: (PastChat.Outcome) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(chat.name ?? "A chat").font(.subheadline.weight(.semibold))
                Text([chat.app.map { "from \($0.capitalized)" }, "\(chat.messages) messages"].compactMap(\.self).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondaryText)
            }
            if let evidence = chat.outcomeEvidence, !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("\u{201C}\(evidence)\u{201D}")
                    .font(.system(.subheadline, design: .serif))
                    .lineLimit(2)
                    .padding(.leading, 9)
                    .overlay(alignment: .leading) { Rectangle().fill(.accent).frame(width: 2) }
            }
            // One row of four, or two rows of two at large text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { chips(PastChat.Outcome.allCases) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) { chips([.date, .number]) }
                    HStack(spacing: 6) { chips([.fizzled, .unmatched]) }
                }
            }
            Text(chat.outcome == nil ? "How did it end?" : "\u{2726} Goodhour's guess. Tap to confirm.")
                .font(.caption)
                .foregroundStyle(.secondaryText)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 18))
    }
}

extension OutcomeCard {
    fileprivate func chips(_ outcomes: [PastChat.Outcome]) -> some View {
        ForEach(outcomes) { outcome in
            let guessed = chat.outcome == outcome
            Button {
                SetupHaptics.choice()
                choose(outcome)
            } label: {
                Text(guessed ? "\u{2726}\(outcome.title)" : outcome.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .frame(minHeight: 34)
                    .background(guessed ? Color.accentSoft : Color(uiColor: .tertiarySystemFill), in: .capsule)
                    .overlay { if guessed { Capsule().stroke(.accent, lineWidth: 1.5) } }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(guessed ? "\(outcome.title), Goodhour's guess. Tap to confirm." : outcome.title)
        }
    }
}

/// Paste a chat, or open a WhatsApp export (`.txt`), and say how you appear in it.
private struct PasteChatSheet: View {
    let add: (_ text: String, _ myName: String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var myName = ""
    @State private var choosingFile = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Paste the chat here", text: $text, axis: .vertical).lineLimit(6...14)
                    Button("Open a WhatsApp export") { choosingFile = true }
                } footer: {
                    Text("In WhatsApp, open the chat, tap its name, then Export Chat, Without Media, and save it to Files.")
                }
                Section {
                    TextField("Your name in the chat", text: $myName)
                } footer: {
                    Text("How you appear in the export, so Goodhour knows which messages are yours.")
                }
            }
            .navigationTitle("Add a chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        SetupHaptics.proceed()
                        let name = myName.trimmingCharacters(in: .whitespaces)
                        add(String(text.prefix(100_000)), name.isEmpty ? nil : name)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.plainText]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let read = try? String(contentsOf: url, encoding: .utf8) { text = read }
            }
        }
    }
}

private struct DatingAppsStep: View {
    @Bindable var model: SetupModel
    @State private var connecting: ConnectedApp?
    @AppStorage(DeveloperMode.key) private var developerMode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.apps) { app in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.app.capitalized)
                        Text(status(app)).font(.footnote).foregroundStyle(.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    switch app.state {
                    case .connected:
                        Image(systemName: "checkmark.circle.fill").font(.title3).accessibilityLabel("Connected")
                    case .notConnected where !DeveloperMode.canConnect(app.app, developer: developerMode),
                         .copilotOnly where !DeveloperMode.canConnect(app.app, developer: developerMode):
                        Text("Coming soon").font(.subheadline).foregroundStyle(.secondaryText)
                    case .notConnected, .broken, .copilotOnly:
                        Button("Connect") {
                            SetupHaptics.choice()
                            connecting = app
                        }
                        .buttonStyle(.secondaryCapsule)
                        .fixedSize()
                    case .noConnector:
                        EmptyView()
                    }
                }
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                if app != model.apps.last { Divider() }
            }
            if model.apps.isEmpty {
                Text("Your apps didn't load. Skip this one: it stays under You.").foregroundStyle(.secondaryText).padding(.vertical, 12)
            }
        }
        .sheet(item: $connecting) { app in
            ConnectAppSheet(client: model.client, app: app.app) {
                Task {
                    await model.reloadApps()
                    await model.refreshSteps()
                }
            }
        }
    }

    private func status(_ app: ConnectedApp) -> String {
        if app.state == .notConnected && !DeveloperMode.canConnect(app.app, developer: developerMode) {
            return "Drafts for now: you copy each message."
        }
        return switch app.state {
        case .connected: "Connected. Matches sync every 15 minutes."
        case .broken: "Stopped working. Connect again."
        case .copilotOnly: "Copilot only: drafts, and you copy."
        case .notConnected: "Not connected yet."
        case .noConnector: "Drafts only: you copy each message."
        }
    }
}

private struct CalendarStep: View {
    @Bindable var model: SetupModel
    @State private var consentPage = ConsentPage()
    @State private var connecting = false
    @State private var refused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.calendarConnected {
                Label("Google Calendar is connected.", systemImage: "checkmark.circle.fill").frame(minHeight: 44)
            } else {
                if let refused {
                    Text(refused).font(.footnote).foregroundStyle(.secondaryText)
                }
                Button("Connect Google Calendar") { Task { await connect() } }
                    .buttonStyle(.secondaryCapsule)
                    .disabled(connecting)
            }
        }
        .padding(.top, 12)
    }

    private func connect() async {
        SetupHaptics.choice()
        connecting = true
        defer { connecting = false }
        do {
            let consent = try await model.client.calendarConsentURL()
            _ = try await consentPage.open(consent)
            model.calendarConnected = try await model.client.calendarConnected()
            refused = model.calendarConnected ? nil : "Google didn't give access. Connect again and choose Allow."
            await model.refreshSteps()
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            refused = "You closed Google's page before allowing access."
        } catch let error as APIError where error.status == 503 {
            refused = "The server isn't set up for Google Calendar yet. Skip this one for now."
        } catch {
            refused = "Google's page didn't open. Try again."
        }
    }
}

/// The last page: each step, done or left for Today.
private struct DoneSummary: View {
    let model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(SetupStep.Step.flowOrder, id: \.self) { step in
                let done = model.isDone(step)
                HStack(spacing: 12) {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(done ? Color.primary : Color.secondaryText)
                    Text(done ? step.title : "\(step.title): later, from Today")
                        .foregroundStyle(done ? Color.primary : Color.secondaryText)
                }
                .padding(.vertical, 9)
            }
        }
        .padding(.top, 8)
    }
}
