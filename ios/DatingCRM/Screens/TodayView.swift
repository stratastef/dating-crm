import SwiftUI

/// Today (ADR 0005): the review count over the color field, then Overdue, Today and Coming up.
struct TodayView: View {
    let client: APIClient
    /// Opens the Review tab: the count is the review queue's one row on Today.
    let openReview: () -> Void
    /// The Review tab's badge, set by each load.
    @Binding var reviewCount: Int

    @State private var today: Today?
    @State private var error: String?
    @State private var path: [Card] = []
    @State private var timeZoneSent = false
    @State private var scrolled: CGFloat = 0
    /// Setup open over Today, on the page of the row tapped.
    @State private var settingUp: SetupOpening?
    @State private var toast: Toast?
    /// The number shown while the count rolls up from 0; nil the rest of the time.
    @State private var rolling: Int?
    /// The count has rolled up in this launch (`CountUp.rolled`), so it shows as it is.
    @State private var rolled = CountUp.rolled
    /// When the color field began to swirl in this launch, if it has.
    @State private var swirled = CountUp.swirled
    /// When something on Today last changed (the count, the hot leads, a date today), so the field swells with it.
    @State private var changed: Date?
    /// This launch's greeting, once Today's first load picked it.
    @State private var greeting = Greeting.current
    @Environment(\.motionReduced) private var motionReduced
    @Environment(\.todayLoaded) private var todayLoaded
    @Environment(\.splashShowing) private var splashShowing

    var body: some View {
        NavigationStack(path: $path) {
            List {
                // The greeting and the count are Today's header: the time of day at once, its line once the first
                // load picked it, then the count as one sentence, the Review button and the setup chip.
                TodayHeader(
                    opener: greeting?.opener ?? Greeting.openerNow, line: greeting?.line,
                    review: today?.review ?? ReviewSummary(), shown: shownCount, setup: today?.setup,
                    openReview: openReview, openSetup: { settingUp = SetupOpening(start: nil) },
                    hideSetup: { Task { await dismissSetup() } }
                )
                .tourSpotlight(.today)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                if let error {
                    InlineError(text: error) { await load() }
                }
                if today == nil && error == nil {
                    SkeletonRows(kind: .card, count: 4)
                }
                if let today {
                    if today.isEmpty {
                        EmptyState(
                            "Nothing for today.",
                            message: "Dates, follow-ups and plans land here on their day. Goodhour keeps the chats going meanwhile."
                        )
                        .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    group("Overdue", today.overdue, accent: true)
                    group("Today", today.today)
                    group("Coming up", today.comingUp)
                }
            }
            .scrollContentBackground(.hidden)
            .background(alignment: .top) { field }
            // Only the first screenful matters to the field, so scrolling further changes nothing.
            .onScrollGeometryChange(for: CGFloat.self) { min(max($0.contentOffset.y + $0.contentInsets.top, 0), 500) } action: {
                scrolled = $1
            }
            // The title stays for the back button and VoiceOver; the greeting stands in for it on screen.
            .navigationTitle("Today")
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: Card.self) { card in
                CardDetailView(client: client, card: card) { _ in }
            }
            .fullScreenCover(item: $settingUp, onDismiss: { Task { await load() } }) { opening in
                SetupView(client: client, start: opening.start) { settingUp = nil }
            }
            .toast($toast)
            .refreshable { await load() }
            .task {
                await load()
                // Under the splash, so Today's faces are there when it goes: from disk after the first launch.
                await PhotoCache.warm(photos)
                todayLoaded()
            }
            // Once per launch, when the splash has gone and Today has its data; never on a tab switch or a resume.
            .task(id: today != nil && !splashShowing) { await countUp() }
            // A soft tap for each step up while the count rolls, and none when a reload changes it.
            .haptic(.count, trigger: rolling) { old, new in
                if let old, let new { new > old } else { false }
            }
        }
    }

    /// Every face Today shows: the Review button's and each item's.
    private var photos: [URL] {
        guard let today else { return [] }
        let items = today.overdue + today.today + today.comingUp
        return today.review.faces.compactMap(\.photoUrl) + items.compactMap(\.card.leadPhotoUrl)
    }

    /// The count as Today shows it: 0 until it rolls up in this launch, then each step, then the live count.
    private var shownCount: Int {
        let count = today?.review.count ?? 0
        if motionReduced || count == 0 { return count }
        return rolling ?? (rolled ? count : 0)
    }

    /// Rolls the count up from 0, a step at a time, as the color field swells and drifts. Once per launch.
    private func countUp() async {
        guard let target = today?.review.count, !splashShowing, !CountUp.rolled else { return }
        CountUp.rolled = true
        guard !motionReduced, target > 0 else {
            rolled = true
            return
        }
        rolling = 0
        rolled = true
        CountUp.swirled = .now
        swirled = CountUp.swirled
        for value in CountUp.steps(to: target) {
            try? await Task.sleep(for: CountUp.step)
            if Task.isCancelled { break }
            rolling = value
        }
        rolling = nil
    }

    private func dismissSetup() async {
        do {
            try await client.setSetupDismissed(true)
            await load()
            toast = Toast(text: "Finish setup hidden. Every step stays under You.") {
                Task {
                    try? await client.setSetupDismissed(false)
                    await load()
                }
            }
        } catch {
            self.error = error.friendly
        }
    }

    /// The soft color field under the status bar (ADR 0009): full with 3 or more waiting, softer with 1 or 2,
    /// gone at 0, and never with Reduce Motion or Low Power Mode. It scrolls away with the count.
    private var field: some View {
        let count = today?.review.count ?? 0
        return ZStack(alignment: .top) {
            Color(uiColor: .systemBackground)
            if !motionReduced {
                ColorField(
                    start: [swirled, changed].compactMap { $0 }.max(),
                    part: Greeting.part(hour: Calendar.current.component(.hour, from: .now)),
                    hot: today?.review.hot ?? 0,
                    live: scrolled < 300
                )
                    .frame(height: 360)
                    // Fade out over the lower part, so the field never ends in a seam above the rows below.
                    .mask {
                        LinearGradient(
                            stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)],
                            startPoint: .top, endPoint: .bottom
                        )
                    }
                    .opacity(count >= 3 ? 1 : count > 0 ? 0.55 : 0)
                    .offset(y: -scrolled)
                    .animation(.easeInOut(duration: 1.2), value: count)
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [TodayItem], accent: Bool = false) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    if item.kind == .rateDate {
                        // The Pipeline's row: the five tiles under the name, one tap rates.
                        VStack(alignment: .leading, spacing: 8) {
                            // A button, not a NavigationLink: a link takes the whole row's taps, tiles too.
                            Button { path.append(item.card) } label: { TodayRow(item: item).contentShape(.rect) }
                                .buttonStyle(.plain)
                            RatingRow(rating: Binding(get: { nil }, set: { value in
                                if let value { Task { await rate(item.card, value) } }
                            }), compact: true)
                            .padding(.leading, 62)
                        }
                    } else {
                        NavigationLink(value: item.card) { TodayRow(item: item) }
                    }
                }
            } header: {
                HStack {
                    Text(title)
                    Spacer()
                    Text(items.count, format: .number)
                }
                .font(.headline)
                // The system's grey header is under 4.5:1; Overdue waits on the user, so it takes the accent.
                .foregroundStyle(accent ? Color.accent : Color.primary)
            }
        }
    }

    private func load() async {
        if !timeZoneSent {
            // Before the first load, so the server's "today" is the phone's. On failure the stored zone stays.
            timeZoneSent = (try? await client.setTimeZone(TimeZone.current.identifier)) != nil
        }
        do {
            let loaded = try await client.today()
            // A reload that changes what Today says swells the field, as the launch does (not the first load).
            if let before = today, Pulse(before) != Pulse(loaded) { changed = .now }
            withAnimation(motionReduced ? .easeInOut : .smooth) {
                today = loaded
                greeting = Greeting.forLaunch(today: loaded)
            }
            reviewCount = loaded.review.count
            error = nil
        } catch {
            if Task.isCancelled { return }  // the user switched tabs; the next visit loads again
            if today != nil && FriendlyError.isOffline(error) { return }  // offline: the status strip says so, and what shows stays
            self.error = error.friendly
        }
    }

    /// A rating from the row's tiles. A good date is the brand moment; a lower one gets no celebration.
    private func rate(_ card: Card, _ stars: Int) async {
        var card = card
        card.dateRating = stars
        if stars >= 4 { HourRing.play() }
        do {
            _ = try await client.update(card)
            await load()
        } catch {
            self.error = "The rating was not saved. Check your connection, then rate the date again."
        }
    }
}

/// Today's count rolling up from 0 once per launch: one step a beat, each with a soft tap, at most 12 steps.
enum CountUp {
    static let step: Duration = .milliseconds(85)
    static let maxSteps = 12
    /// True once the count has rolled up, or had nothing to roll, in this launch. It lives as long as the process, so
    /// neither a tab switch nor a resume rolls it again.
    @MainActor static var rolled = false
    /// When the color field began to swirl in this launch.
    @MainActor static var swirled: Date?

    /// The numbers shown on the way up to `target`, ending at it: every number up to 12, then 12 even steps.
    static func steps(to target: Int) -> [Int] {
        guard target > 0 else { return [] }
        let count = min(target, maxSteps)
        return (1...count).map { ($0 * target + count - 1) / count }
    }
}

/// Today's header (direction A, version 1): the part of the day as a small label, the greeting's warm line under it,
/// then one New York sentence with the review count ("7 replies are waiting on you, 2 of them hot."), then the Review
/// button with the faces of who waits first and, while setup has steps left, the setup chip. Text is in `.primary`
/// over the color field, where the grey `.secondaryText` falls to about 2:1; the line is told apart by size.
private struct TodayHeader: View {
    let opener: String
    let line: String?
    let review: ReviewSummary
    /// The number to show: the count, or a step of it rolling up.
    let shown: Int
    let setup: SetupSummary?
    let openReview: () -> Void
    let openSetup: () -> Void
    let hideSetup: () -> Void

    @Environment(\.motionReduced) private var motionReduced

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(opener.uppercased())
                    .font(.footnote.weight(.bold))
                    .tracking(1.2)
                    .accessibilityAddTraits(.isHeader)
                Text(line ?? " ")
                    .font(.system(.callout, design: .serif))
                    .opacity(line == nil ? 0 : 0.85)  // holds its place, so nothing jumps when the line comes in
                    .animation(.easeInOut(duration: 0.4), value: line)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if review.count > 0 {
                sentence(shown)
                    .font(.system(.title, design: .serif, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(motionReduced ? .opacity : .numericText(value: Double(shown)))
                    .animation(.snappy(duration: 0.15), value: shown)
                    .padding(.top, Space.m)
                    .accessibilityLabel(sentence(review.count))
            }
            if review.count > 0 || setup != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.s) { actions }
                    VStack(alignment: .leading, spacing: Space.s) { actions }
                }
                .padding(.top, Space.l)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Space.s)
    }

    @ViewBuilder
    private var actions: some View {
        if review.count > 0 {
            ReviewButton(faces: review.faces, one: review.count == 1, action: openReview)
        }
        if let setup {
            SetupChip(stepsLeft: setup.stepsLeft, open: openSetup, hide: hideSetup)
        }
    }

    /// "7 replies are waiting on you, 2 of them hot.", with `number` as the count: the count in the accent color,
    /// the hot leads in `.hot`. Grammar follows the real count, so the roll-up from 0 never reads "0 replies".
    private func sentence(_ number: Int) -> Text {
        let count = review.count
        let hot = review.hot
        // No-break spaces keep "7 replies" and "2 of them hot" on one line each, so the sentence never strands a
        // lone number at the end of a line.
        let replies = Text(count == 1 ? "\(number)\u{00A0}reply" : "\(number)\u{00A0}replies").foregroundStyle(.accent)
        let verb = count == 1 ? "is" : "are"
        let tail: Text = switch hot {
        case 0: Text(".")
        case _ where count == 1: Text(", and it's \(Text("hot").foregroundStyle(.hot)).")
        case _ where hot >= count: Text(", all\u{00A0}of\u{00A0}them\u{00A0}\(Text("hot").foregroundStyle(.hot)).")
        default: Text(", \(Text("\(hot)").foregroundStyle(.hot))\u{00A0}of\u{00A0}them\u{00A0}hot.")
        }
        return Text("\(replies) \(verb) waiting on you\(tail)")
    }
}

/// The header's main action: up to 3 faces of who waits first, overlapping, then "Review them". Opens Review.
private struct ReviewButton: View {
    let faces: [ReviewSummary.Face]
    let one: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                if !faces.isEmpty {
                    HStack(spacing: -9) {
                        ForEach(Array(faces.enumerated()), id: \.offset) { _, face in
                            Avatar(name: face.name, photo: face.photoUrl, size: 30)
                                .overlay { Circle().stroke(.primary, lineWidth: 2) }
                        }
                    }
                }
                Text(one ? "Review it" : "Review them")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(uiColor: .systemBackground))
            .padding(.leading, faces.isEmpty ? Space.l : 7)
            .padding(.trailing, Space.l)
            .frame(minHeight: 44)
            .background(.primary, in: .capsule)
            .fixedSize()
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens Review")
    }
}

/// "Setup 2 of 5" with a small ring, beside the Review button while setup has steps left. Opens setup on those
/// steps; holding it offers Hide, with Undo in a toast (every step stays under You).
private struct SetupChip: View {
    let stepsLeft: Int
    let open: () -> Void
    let hide: () -> Void

    @Environment(\.motionReduced) private var motionReduced
    @State private var shown = 0.0

    private var total: Int { SetupStep.Step.allCases.count }
    private var done: Int { max(total - stepsLeft, 0) }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 7) {
                ProgressRing(progress: shown)
                Text("Setup \(done) of \(total)")
            }
            .font(.subheadline.weight(.semibold))
            .padding(.leading, 9)
            .padding(.trailing, 14)
            .frame(minHeight: 44)
            .fixedSize()
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .contextMenu {
            Button("Hide Finish setup", systemImage: "eye.slash", action: hide)
        }
        .accessibilityLabel("Finish setup, \(done) of \(total) steps done")
        .accessibilityAction(named: "Hide Finish setup", hide)
        .task(id: stepsLeft) {
            let target = Double(done) / Double(max(total, 1))
            withAnimation(motionReduced ? nil : .easeOut(duration: 0.8).delay(0.2)) { shown = target }
        }
    }
}

/// Setup's progress as a small ring: a faint track and the accent arc for the share done.
private struct ProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondaryText.opacity(0.3), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

/// Indigo, amber and pink, fading into the page. For 1.8 s from `start` (Today's count rolling up at launch) the
/// field swells and its middle drifts, then settles back where it was. Coming back to it later shows it at rest.
/// What a reload has to change for the field to swell: the count, the hot leads, the dates today.
private struct Pulse: Equatable {
    let count, hot, dates: Int
    init(_ today: Today) {
        count = today.review.count
        hot = today.review.hot
        dates = today.today.filter { $0.kind == .date }.count
    }
}

/// The color field, alive: it breathes slowly while Today is on screen, swells for 1.8 s from `start` (the launch,
/// or a reload that changed something), warms toward pink with hot leads, and takes the part of the day's colors.
/// The top row never moves or changes, because the greeting sits on it and needs 4.5:1.
private struct ColorField: View {
    let start: Date?
    let part: Greeting.Part
    let hot: Int
    /// On screen and near the top; off, the field holds still and draws nothing new.
    let live: Bool

    @State private var visible = false
    @Environment(\.colorScheme) private var scheme
    private static let duration = 1.8
    /// One slow breath, in seconds.
    private static let breath = 14.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !(visible && live))) { context in
            let progress = start.map { min(max(context.date.timeIntervalSince($0) / Self.duration, 0), 1) } ?? 1
            let breathing = sin(context.date.timeIntervalSinceReferenceDate / Self.breath * 2 * .pi)
            mesh(wave: sin(progress * .pi), breathing: breathing)
        }
        .accessibilityHidden(true)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .animation(.easeInOut(duration: 1.2), value: hot)
        .animation(.easeInOut(duration: 2), value: part)
    }

    /// The field at `wave`, 0 at rest to 1 at the height of the swell, with `breathing` (-1 to 1) on top.
    private func mesh(wave: Double, breathing: Double) -> some View {
        let page = Color(uiColor: .systemBackground)
        let dark = scheme == .dark
        let tone = Self.tone(part)
        let drift = Float(wave) + 0.12 * Float(breathing)
        let sway = Float(0.04 * breathing)
        let glow = (1 + 0.5 * wave + 0.08 * breathing) * tone.glow
        let heat = min(Double(hot), 3) / 3
        let points: [SIMD2<Float>] = [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5 - 0.1 * drift], [0.4 + 0.22 * drift + sway, 0.45 + 0.12 * drift], [1, 0.55 + 0.1 * drift - sway],
            [0, 1], [0.5, 1], [1, 1],
        ]
        let colors: [Color] = [
            // On black, amber goes muddy brown: dark mode takes pink in that corner. And less pink behind the
            // header sentence in dark mode, which keeps the accent count's contrast.
            .accent.opacity(0.55), .accent.opacity(0.35), dark ? Self.pink.opacity(0.3) : Self.amber.opacity(0.35),
            Self.pink.opacity((0.2 + 0.2 * wave + 0.12 * heat) * tone.pink * (dark ? 0.6 : 1)),
            .accent.opacity(0.12 * glow),
            Self.amber.opacity(0.15 * glow * tone.amber),
            page, page, page,
        ]
        return MeshGradient(width: 3, height: 3, points: points, colors: colors)
    }

    private static let amber = Color(red: 0.96, green: 0.62, blue: 0.04)
    private static let pink = Color(red: 0.93, green: 0.28, blue: 0.6)

    /// The part of the day's mix: amber in the morning, pink in the evening, all of it dimmer late at night.
    static func tone(_ part: Greeting.Part) -> (amber: Double, pink: Double, glow: Double) {
        switch part {
        case .earlyMorning: (1.5, 0.7, 0.9)
        case .morning: (1.4, 0.8, 1)
        case .afternoon: (1, 1, 1)
        case .evening: (0.8, 1.4, 1)
        case .lateNight: (0.6, 1.1, 0.75)
        }
    }
}

/// A Today row: the face, the name or "Date with …", what to do, and when.
private struct TodayRow: View {
    let item: TodayItem

    var body: some View {
        HStack(spacing: 14) {
            Avatar(name: item.card.name, photo: item.card.leadPhotoUrl)
            AdaptiveStack {
                // Full width, so the time sits at the trailing edge, or under the text at accessibility sizes.
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.kind == .date ? "Date with \(item.card.name)" : item.card.name).font(.headline)
                    if let line {
                        Text(line).font(.subheadline).foregroundStyle(.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                time
                    .font(.subheadline)
                    // Overdue waits on the user.
                    .foregroundStyle(item.daysLate == nil ? Color.secondaryText : Color.accent)
            }
        }
    }

    private var line: String? {
        switch item.kind {
        case .date: nil
        case .nextAction: item.card.nextAction
        case .stalled: "Revive or archive"
        case .rateDate: "How was the date?"
        }
    }

    @ViewBuilder
    private var time: some View {
        switch item.kind {
        case .date:
            if let start = item.startsAt {
                let clock = start.formatted(date: .omitted, time: .shortened)
                Text(RelativeTime.daysFrom(.now, to: start) == 0 ? clock : "\(RelativeTime.day(start)) \(clock)")
            }
        case .nextAction:
            if let due = item.dueDate { Text(RelativeTime.due(due)) }
        case .stalled:
            if let last = item.card.lastActivity {
                Text("quiet \(RelativeTime.since(last))")
                    .accessibilityLabel("quiet, last message \(last.formatted(.relative(presentation: .named)))")
            }
        case .rateDate:
            if let changed = item.card.stageChangedAt { Text(RelativeTime.day(changed)) }
        }
    }
}
