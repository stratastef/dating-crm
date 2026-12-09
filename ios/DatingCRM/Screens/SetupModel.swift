import Foundation
import Observation

/// One page of the setup flow, in the order it runs. Most pages belong to one of the server's setup steps; past chats
/// has none (it is optional and needs a server with `/past-chats`), and `done` closes the flow.
enum SetupPage: Hashable, CaseIterable {
    case preferences, pastChats, voice, autonomy, swipeLayout, datingApps, calendar, done

    /// The server step this page completes.
    var step: SetupStep.Step? {
        switch self {
        case .preferences: .preferences
        case .voice: .voice
        case .autonomy, .swipeLayout: .swipeLayoutAndAutonomy
        case .datingApps: .datingApps
        case .calendar: .calendar
        case .pastChats, .done: nil
        }
    }

    /// The pages to run, in order, ending with `done`. A first run shows every page, so the user sees what each one
    /// is even when another device did it. Later runs (Finish setup on Today) show only the steps not done, and past
    /// chats only while there are none. `start` opens on that page and keeps the ones after it.
    static func pages(
        steps: [SetupStep], firstRun: Bool, pastChatsAvailable: Bool, hasPastChats: Bool, start: SetupPage? = nil
    ) -> [SetupPage] {
        let left = Set(steps.filter { !$0.done }.map(\.step))
        var pages = allCases.filter { page in
            switch page {
            case .done: false
            case .pastChats: pastChatsAvailable && (firstRun || !hasPastChats)
            default: firstRun || page.step.map(left.contains) == true
            }
        }
        if let start, let index = pages.firstIndex(of: start) {
            pages = Array(pages[index...])
        }
        return pages + [.done]
    }
}

/// What the setup flow loads and saves. Every choice saves as it is made (text a second after typing stops), so
/// Skip, Back and Finish later never lose anything.
@MainActor
@Observable
final class SetupModel {
    let client: APIClient

    var steps: [SetupStep] = []
    var preferences = Preferences()
    var savedPreferences: Preferences?
    var voice: Voice?
    var answers: [String: String] = [:]
    var pastChats: [PastChat] = []
    /// False when the server has no `/past-chats` yet: the page is left out.
    var pastChatsAvailable = false
    var autonomy: [String: AutonomyLevel] = [:]
    var swipeLayout: SwipeLayout?
    var apps: [ConnectedApp] = []
    var calendarConnected = false
    /// Something being imported: the past-chats page shows it in place of its buttons.
    var importing: String?
    /// The last failure, in words, shown in the panel until the next success.
    var error: String?

    init(client: APIClient) {
        self.client = client
    }

    /// Everything the pages show, at once. Only `/setup` is needed to start: a page whose data failed shows the
    /// error and still lets the user go on.
    func load() async throws {
        steps = try await client.setup()
        async let preferences = try? client.preferences()
        async let voice = try? client.voice()
        async let autonomy = try? client.autonomy()
        async let layout = try? client.swipeLayout()
        async let apps = try? client.connectedApps()
        async let calendar = try? client.calendarConnected()
        async let chats = loadPastChats()
        if let loaded = await preferences {
            self.preferences = loaded
            savedPreferences = loaded
        }
        if let loaded = await voice {
            self.voice = loaded
            answers = loaded.answers
        }
        self.autonomy = await autonomy ?? [:]
        swipeLayout = await layout ?? nil
        self.apps = await apps ?? []
        calendarConnected = await calendar ?? false
        await chats
    }

    private func loadPastChats() async {
        do {
            pastChats = try await client.pastChats()
            pastChatsAvailable = true
        } catch {
            // 404 is a server without past chats; anything else is a passing failure, and the page stays.
            pastChatsAvailable = (error as? APIError)?.status != 404
        }
    }

    func refreshSteps() async {
        if let steps = try? await client.setup() { self.steps = steps }
    }

    func isDone(_ step: SetupStep.Step) -> Bool {
        steps.first { $0.step == step }?.done ?? false
    }

    // Preferences.

    /// The three quick answers to "What are you looking for?", each a sentence the wishes start with.
    struct LookingFor: Identifiable {
        let title: String
        let detail: String
        /// The sentence the wishes start with.
        let wish: String

        var id: String { wish }
    }

    static let lookingFor = [
        LookingFor(title: "A relationship", detail: "Fewer, slower chats that lead to a real date.", wish: "I'm looking for a relationship."),
        LookingFor(title: "Something casual", detail: "Light and fun, plans come quickly.", wish: "I'm looking for something casual."),
        LookingFor(title: "Open to both", detail: "Read each match and follow their lead.", wish: "I'm open to a relationship or something casual."),
    ]

    /// Which quick answer the wishes start with, if any.
    var lookingFor: String? {
        Self.lookingFor.first { preferences.wishes.hasPrefix($0.wish) }?.wish
    }

    /// Puts the quick answer first in the wishes, keeping anything the user wrote after it.
    func chooseLookingFor(_ wish: String) {
        var rest = preferences.wishes
        if let current = lookingFor { rest = String(rest.dropFirst(current.count)) }
        rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        preferences.wishes = rest.isEmpty ? wish : "\(wish) \(rest)"
    }

    /// The words after the quick answer, which the field edits.
    var ownWords: String {
        get {
            guard let current = lookingFor else { return preferences.wishes }
            return String(preferences.wishes.dropFirst(current.count)).trimmingCharacters(in: .whitespaces)
        }
        set {
            let own = newValue.trimmingCharacters(in: .newlines)
            if let current = lookingFor {
                preferences.wishes = own.isEmpty ? current : "\(current) \(own)"
            } else {
                preferences.wishes = own
            }
        }
    }

    func savePreferences(_ wanted: Preferences) async {
        do {
            savedPreferences = try await client.save(wanted)
            error = nil
        } catch {
            if !Task.isCancelled { self.error = "Not saved. Check your connection, then try again." }
        }
    }

    // Voice.

    /// The answers to send: a question left blank has no answer.
    var answered: [String: String] {
        answers.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// One of Claude's guesses as the voice page shows it: kept until the user unticks it, and changed when they
    /// pick another answer.
    struct Guess: Identifiable, Equatable {
        let question: String
        let guessed: String
        var answer: String
        var quote: String
        var kept = true
        var id: String { question }
        /// Unticked, or answered differently from the guess.
        var changed: Bool { !kept || answer != guessed }
    }

    /// Claude's guesses from the past chats, for questions with no answer yet. Empty until read, and when there is
    /// nothing to read or the read failed: then every question is asked with tap answers.
    var guesses: [Guess] = []
    /// True while Claude reads the past chats.
    var readingChats = false
    private var chatsRead = false
    /// The tap questions answered on the voice page this time, for the text Continue sends.
    var answeredHere: Set<String> = []

    /// Reads the past chats once, when the voice page opens with some imported. A failed read asks with taps instead.
    func readChats() async {
        guard !chatsRead, !pastChats.isEmpty else { return }
        chatsRead = true
        readingChats = true
        defer { readingChats = false }
        let read = (try? await client.readChats()) ?? []
        let answered = answered
        guesses = read.filter { answered[$0.question] == nil }.map {
            Guess(question: $0.question, guessed: $0.answer, answer: $0.answer, quote: $0.quote)
        }
    }

    /// The questions asked with tap answers: every question without a guess.
    var tapQuestions: [String] {
        (voice?.questions ?? []).filter { question in !guesses.contains { $0.question == question } }
    }

    /// Writes the kept guesses into the answers and saves them. Continue and Finish later on the voice page call it,
    /// so a guess counts only once the user has seen the list.
    func keepGuesses() async {
        guard !guesses.isEmpty else { return }
        for guess in guesses {
            let answer = guess.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            answers[guess.question] = guess.kept && !answer.isEmpty ? answer : nil
        }
        if answered != voice?.answers { await saveAnswers(answered) }
    }

    /// An answer split into the options it picks and the rest, the user's own words. Options are joined by ", ".
    /// Nothing is trimmed, so own words being typed keep their trailing space or comma.
    static func picked(_ answer: String, from options: [String]) -> (options: [String], own: String) {
        let parts = answer.isEmpty ? [] : answer.components(separatedBy: ", ")
        return (options.filter(parts.contains), parts.filter { !options.contains($0) }.joined(separator: ", "))
    }

    /// The answer for picked options, in the options' order, then the user's own words.
    static func answer(picking picked: [String], from options: [String], own: String) -> String {
        let blank = own.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return (options.filter(picked.contains) + (blank ? [] : [own])).joined(separator: ", ")
    }

    func saveAnswers(_ answers: [String: String]) async {
        do {
            voice = try await client.saveAnswers(answers)
            error = nil
        } catch {
            if !Task.isCancelled { self.error = "Not saved. Check your connection, then try again." }
        }
    }

    // Past chats.

    /// The newest chat whose outcome the user hasn't confirmed: the one the page asks about.
    var unconfirmed: PastChat? { pastChats.first { !$0.confirmed } }

    var confirmedCount: Int { pastChats.count(where: \.confirmed) }

    /// The first connected dating app, which the Dating app tile imports from.
    var connectedApp: String? {
        apps.first { $0.state == .connected }?.app
    }

    func importFromApp(_ app: String) async {
        await run("Reading your \(app.capitalized) chats…") {
            let imported = try await client.importPastChats(fromApp: app)
            merge(imported)
        }
        await awaitLabels()
    }

    /// Claude labels chats copied from a dating app in the background, so their guesses arrive on `/past-chats` a
    /// few seconds later: ask again every 2 seconds, for up to 20 seconds, until none is waiting.
    private func awaitLabels() async {
        for _ in 0..<10 {
            guard pastChats.contains(where: { $0.outcome == nil && !$0.confirmed }) else { return }
            guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            if let chats = try? await client.pastChats() { pastChats = chats }
        }
    }

    /// Screenshots of one chat, oldest first, as one past chat.
    func importScreenshots(_ jpegs: [Data]) async {
        await run(jpegs.count == 1 ? "Reading the screenshot…" : "Reading \(jpegs.count) screenshots…") {
            var chat: PastChat?
            for jpeg in jpegs {
                chat = try await client.importPastChat(screenshot: jpeg, addingTo: chat?.id)
            }
            if let chat { merge([chat]) }
        }
    }

    func importText(_ text: String, myName: String?) async {
        await run("Reading the chat…") {
            merge([try await client.importPastChat(text: text, myName: myName)])
        }
    }

    /// Shows the label as confirmed at once (Continue fills on the tap, not when the server answers), and puts it back
    /// if the save fails.
    func setOutcome(_ outcome: PastChat.Outcome, for chat: PastChat) async {
        let before = pastChats
        if let index = pastChats.firstIndex(where: { $0.id == chat.id }) {
            pastChats[index].outcome = outcome
            pastChats[index].outcomeBy = .user
        }
        do {
            merge([try await client.setOutcome(outcome, pastChatID: chat.id)])
            error = nil
        } catch {
            pastChats = before
            self.error = "The label was not saved. Check your connection, then try again."
        }
    }

    /// New chats first, replacing ones already shown.
    private func merge(_ chats: [PastChat]) {
        let ids = Set(chats.map(\.id))
        pastChats = chats + pastChats.filter { !ids.contains($0.id) }
    }

    private func run(_ what: String, _ work: () async throws -> Void) async {
        importing = what
        defer { importing = nil }
        do {
            try await work()
            error = nil
        } catch let failure as APIError where failure.status == 422 {
            error = "No messages were found in that. Try a screenshot that shows the chat bubbles."
        } catch let failure as APIError where failure.status == 502 {
            error = "Goodhour couldn't read that one. Try again."
        } catch {
            self.error = "The chat was not added. Check your connection, then try again."
        }
    }

    // Autonomy and swipe layout.

    /// Stores every level as shown: keeping the defaults is a choice too, so the step counts as done.
    func saveAutonomy() async {
        for (job, level) in autonomy {
            if let saved = try? await client.setAutonomy(job: job, level: level) { autonomy = saved }
        }
    }

    func chooseAutonomy(_ level: AutonomyLevel, job: String) {
        let before = autonomy
        autonomy[job] = level
        Task {
            do {
                autonomy = try await client.setAutonomy(job: job, level: level)
                error = nil
            } catch {
                autonomy = before
                self.error = "Your choice was not saved. Check your connection, then try again."
            }
        }
    }

    /// One at a time until the user picks: Continue stores what is shown.
    var shownLayout: SwipeLayout { swipeLayout ?? .oneAtATime }

    func chooseLayout(_ layout: SwipeLayout) async {
        let before = swipeLayout
        swipeLayout = layout
        do {
            swipeLayout = try await client.setSwipeLayout(layout)
            error = nil
        } catch {
            swipeLayout = before
            self.error = "Your swipe layout was not saved. Check your connection, then try again."
        }
    }

    // Dating apps and calendar.

    func reloadApps() async {
        if let apps = try? await client.connectedApps() { self.apps = apps }
    }
}
