import SwiftUI

/// Swipe copilot: Goodhour's pre-screen calls like, pass or "not sure" for each swipe candidate, and the user
/// decides every one in the Swipe style they chose (ADR 0004): Goodhour deals (a deck, swiped one card at a time) or
/// Goodhour sorts (a grid of its picks, checked and sent together). A swipe waits out the toast before it is sent, so
/// Undo leaves nothing on the dating app. In the deck, Undo is a pill in the header (with a draining ring), so the card runs to the tab bar; grid batches keep the toast. With swiping Off, the tab says how to turn it on.
struct SwipeView: View {
    let client: APIClient
    /// Holds the level, layout and candidates (`SwipeTab`), prefetched at launch, so the tab opens with them.
    let cache: TabCache

    // shortcut: Tinder is the only app with a connector. Add a picker when a second one can swipe.
    private let app = "tinder"

    private var swiping: AutonomyLevel? { cache.swipe?.swiping }
    private var layout: SwipeLayout? {
        get { cache.swipe?.layout }
        nonmutating set { cache.swipe?.layout = newValue }
    }
    private var candidates: [SwipeCandidate] {
        get { cache.swipe?.candidates ?? [] }
        nonmutating set { cache.swipe?.candidates = newValue }
    }
    /// A load has come back, or failed: the empty state shows.
    @State private var attempted = false
    private var loaded: Bool { cache.swipe != nil || attempted }
    @State private var busy = false
    @State private var error: String?
    @State private var notice: String?
    @State private var toast: Toast?
    /// Swiped here, but the swipe waits out the toast: a reload must not show them again.
    @State private var held: Set<Int> = []
    /// The batch as it loaded, for the deck's progress and the summary at the end.
    @State private var batch: [SwipeCandidate] = []
    /// What the user chose since the batch loaded, by candidate.
    @State private var decided: [Int: Swipe] = [:]
    /// The candidate whose full profile is open.
    @State private var profile: SwipeCandidate?
    /// Here, not on the buttons: a swipe takes its profile off the screen at once.
    @State private var haptic: Haptic?
    /// Agreements with Goodhour in a row, for the deck's streak.
    @State private var streak = 0
    /// A batch just sent from the sorted grid: its faces fly into the ring while Undo is on offer.
    @State private var sending: [SwipeCandidate]?
    /// The deck's last swipe, undoable from the header for 5 seconds.
    @State private var lastSwipe: PendingUndo?
    /// Which send the sending screen belongs to, so only its own timer takes it down.
    @State private var sendingID: UUID?
    /// What the last grid send sent, for the grid's lead while "not sure" ones still wait.
    @State private var sentLine: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if swiping != .off {
                header
            }
            Group {
                if swiping == .off {
                    off
                } else if let sending {
                    SendingView(faces: sending)
                        .background(Color(uiColor: .systemBackground))
                        // In and out in one frame: a fade drew the ring over whatever came next.
                        .transition(.identity)
                } else if loaded && candidates.isEmpty {
                    finished
                } else if layout == .sorted {
                    VStack(alignment: .leading, spacing: 0) {
                        if let error {
                            ErrorRow(text: error) { await refresh() }.padding(.horizontal, 16)
                        }
                        SwipeSorted(candidates: candidates, open: { profile = $0 }, send: decide, sentLine: sentLine)
                            // The notice floats over the top for a moment, so the rows never move under a thumb.
                            .overlay(alignment: .top) {
                                if let notice {
                                    Text(notice)
                                        .font(.footnote)
                                        .padding(12)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color(uiColor: .secondarySystemBackground),
                                                    in: .rect(cornerRadius: 14))
                                        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                                        .padding(.horizontal, 16)
                                        .padding(.top, 4)
                                        .transition(.opacity)
                                        .onTapGesture { withAnimation { self.notice = nil } }
                                }
                            }
                            .animation(.easeInOut(duration: 0.2), value: notice)
                    }
                } else {
                    deck
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        // On the whole tab, so a swipe's Undo outlives the last card; the deck makes room for it.
        .toast($toast)
        .navigationTitle("Swipe")
        // The title is drawn by `header`, with the count beside it, as in the approved mockups.
        .toolbarVisibility(swiping == .off ? .automatic : .hidden, for: .navigationBar)
        .sheet(item: $profile) { candidate in
            MatchProfileView(
                client: client, person: .init(candidate: candidate),
                actions: .swipe(suggested: candidate.suggestion.swipe) { decide([(candidate, $0)]) })
        }
        // Again on every return to the tab: the level or style may have changed under You.
        .task { await refresh() }
        .haptic(haptic)
    }

    /// "Swipe  14 new" and a round glass button with Find profiles and the Swipe style.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Swipe")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            if !candidates.isEmpty, layout != .sorted, sending == nil {
                Text("\(candidates.count) new").font(.subheadline).foregroundStyle(.secondaryText)
            }
            Spacer()
            if let lastSwipe {
                UndoPill(pending: lastSwipe) {
                    lastSwipe.run()
                    withAnimation(.snappy) { self.lastSwipe = nil }
                }
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 10 }
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
            Menu {
                Button("Find profiles", systemImage: "arrow.clockwise") { findMore() }
                    .disabled(busy)
                Picker("Swipe style", selection: Binding { layout ?? .deck } set: { choose($0) }) {
                    ForEach(SwipeLayout.allCases) { style in
                        Label(style.title, systemImage: style.systemImage).tag(style)
                    }
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .accessibilityLabel("Swipe options")
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 10 }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    private func choose(_ style: SwipeLayout) {
        let before = layout
        layout = style
        Task {
            do {
                layout = try await client.setSwipeLayout(style)
            } catch {
                layout = before
                self.error = "Couldn't change the Swipe style. Tap to try again."
            }
        }
    }

    // MARK: Off

    private var off: some View {
        // Scrolls only when it does not fit, at the largest text sizes, so the link stays reachable.
        ViewThatFits(in: .vertical) {
            offExplanation
            ScrollView { offExplanation }
        }
    }

    private var offExplanation: some View {
        ContentUnavailableView {
            Label("Swiping is off", systemImage: "rectangle.stack")
        } description: {
            Text("""
            Set Swipe to Copilot under Autopilot: Goodhour calls like or pass on each profile, and you decide. \
            On Autopilot it swipes alone, within your swipe limits.
            """)
            .foregroundStyle(.secondaryText)
        } actions: {
            NavigationLink("Open Autopilot") { AutopilotView(client: client) }
                .buttonStyle(.primaryCapsule)
                .fontDesign(.default)
                .tourSpotlight(.swipe)
        }
        .fontDesign(.serif)
    }

    // MARK: Goodhour deals

    /// Goodhour's likes and passes first, in the server's order, then the ones it is not sure about.
    private var dealt: [SwipeCandidate] {
        candidates.sorted { ($0.suggestion == .unsure ? 1 : 0, $0.id) < ($1.suggestion == .unsure ? 1 : 0, $1.id) }
    }

    private var deck: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error {
                ErrorRow(text: error) { await refresh() }
            }
            if !batch.isEmpty {
                ProgressStrip(batch: batch, decided: decided)
                    // Out before the notice comes in, back after it has gone: the two never show at once.
                    .opacity(notice == nil ? 1 : 0)
                    .animation(notice == nil ? .easeIn(duration: 0.15).delay(0.15) : .easeOut(duration: 0.15),
                               value: notice == nil)
                    // The notice sits over the counters for a moment, so the card and its buttons never move.
                    .overlay {
                        if let notice {
                            Text(notice)
                                .font(.caption)
                                .lineLimit(2)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 12)
                                // Exactly the strip's height: a taller notice pushed the card down.
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .fixedSize(horizontal: false, vertical: false)
                                // Opaque, so the counters under it never read through while it comes or goes.
                                .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 14))
                                .transition(.asymmetric(
                                    insertion: .opacity.animation(.easeIn(duration: 0.15).delay(0.15)),
                                    removal: .opacity.animation(.easeOut(duration: 0.15))))
                                .onTapGesture { withAnimation { self.notice = nil } }
                        }
                    }
            }
            let cards = Array(dealt.prefix(2))
            if !cards.isEmpty {
                SwipeDeck(
                    cards: cards,
                    streak: streak,
                    open: { profile = $0 },
                    decide: { candidate, swipe in decide([(candidate, swipe)]) },
                    answer: answer)
            }
        }
        .padding(.horizontal, 8)
        // Undo lives in the header, so the card runs down to the tab bar.
        .padding(.bottom, 6)
    }

    // MARK: The end of a batch

    /// When nothing waits: what this batch sent, or, before any swipe, how to get some.
    private var finished: some View {
        ScrollView {
            VStack(spacing: 16) {
                messages
                if decided.isEmpty {
                    empty
                } else {
                    summary
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 80)
        }
        .refreshable { await refresh() }
    }

    /// The sorted mockup's "sent" screen: the hour mark, what went out, the faces liked, what Goodhour takes from the
    /// user's answers, and the next batch.
    private var summary: some View {
        let likes = batch.filter { decided[$0.id] == .like }
        let passes = decided.values.filter { $0 == .pass }.count
        let answered = batch.filter { $0.suggestion == .unsure && decided[$0.id] != nil }
        return VStack(spacing: 0) {
            HourMark()
                .frame(width: 64, height: 64)
                .padding(.top, 30)
                .accessibilityHidden(true)
            Text(Self.summaryLine(likes: likes.count, passes: passes))
                .font(.system(size: 28, weight: .semibold, design: .serif))
                .multilineTextAlignment(.center)
                .padding(.top, 14)
            if !likes.isEmpty {
                HStack(spacing: -10) {
                    ForEach(likes.prefix(6)) { candidate in
                        Avatar(name: candidate.name, photo: candidate.stills.first, size: 44)
                            .overlay { Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 3) }
                    }
                }
                .padding(.top, 20)
                .accessibilityHidden(true)
            }
            if !answered.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label { Text("LEARNED") } icon: { HourMark().frame(width: 14, height: 14) }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.speaking)
                    Text(Self.learnedLine(answered.map(\.name)))
                        .fontDesign(.serif)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.accentSoft.opacity(0.5), in: .rect(cornerRadius: 20))
                .overlay {
                    RoundedRectangle(cornerRadius: 20)
                        .strokeBorder(.speaking, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
                .padding(.top, 22)
            }
            Button(action: findMore) {
                HStack(spacing: 10) {
                    Image(systemName: "calendar")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Find the next batch").font(.subheadline.weight(.semibold))
                        Text("Goodhour sorts it as soon as you ask.").font(.footnote).foregroundStyle(.secondaryText)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondaryText)
                }
                .padding(14)
                .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 18))
                .contentShape(.rect(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity)
    }

    static func summaryLine(likes: Int, passes: Int) -> String {
        let parts = [likes > 0 ? "\(likes) \(likes == 1 ? "like" : "likes")" : nil,
                     passes > 0 ? "\(passes) \(passes == 1 ? "pass" : "passes")" : nil].compactMap(\.self)
        return parts.joined(separator: " and ") + " sent."
    }

    /// What Goodhour takes from answered "not sure" profiles. Honest: the answers feed the next sort, no setting moves.
    static func learnedLine(_ names: [String]) -> String {
        let who = names.count == 1 ? names[0] : "\(names.count) people"
        return "Your answers on \(who) go into how I sort the next batch."
    }

    // MARK: Shared

    @ViewBuilder private var messages: some View {
        if let error {
            ErrorRow(text: error) { await refresh() }
        }
        if let notice {
            Text(notice).foregroundStyle(.secondaryText)
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No profiles waiting", systemImage: "person.2")
        } description: {
            Text("Goodhour sorts the next ones when you ask.").foregroundStyle(.secondaryText)
        } actions: {
            Button("Find profiles") { findMore() }
                .buttonStyle(.primaryCapsule)
                .fontDesign(.default)
                .disabled(busy)
        }
        .fontDesign(.serif)
    }

    private func findMore() {
        Task { await load { try await client.suggestSwipes(app: app) } }
    }

    /// Level, layout and candidates in one step (`SwipeTab`), so the screen never shows a new layout with old
    /// candidates.
    private func refresh() async {
        await load {
            let tab = try await SwipeTab.load(client)
            cache.swipe = SwipeTab(swiping: tab.swiping, layout: tab.layout, candidates: candidates)
            return tab.candidates
        }
    }

    private func load(_ fetch: () async throws -> [SwipeCandidate]) async {
        busy = true
        do {
            let fresh = try await fetch().filter { !held.contains($0.id) }
            if cache.swipe == nil { cache.swipe = try await SwipeTab.load(client) }
            // Profiles the batch has not seen make a new batch; a reload of the same ones keeps the progress.
            let known = Set(batch.map(\.id))
            if !fresh.allSatisfy({ known.contains($0.id) }) {
                batch = fresh
                decided = [:]
                sentLine = nil
                streak = 0
            }
            candidates = fresh
            error = nil
        } catch {
            if !Task.isCancelled {  // a tab switch mid-load keeps what shows; the next visit loads again
                self.error = "Couldn't load the profiles. Tap to try again."
            }
        }
        busy = false
        attempted = true
    }

    /// Takes the candidates off the screen now and sends the swipes when the toast is gone, unless Undo comes first.
    private func decide(_ decisions: [(candidate: SwipeCandidate, swipe: Swipe)]) {
        let ids = Set(decisions.map(\.candidate.id))
        notice = nil
        haptic = Haptic(decisions.contains { $0.swipe == .like } ? .press : .tap)
        // A batch from the sorted grid: the sending screen takes over in the same frame, before anything under it
        // changes, so neither the old rows nor the summary show through. Its liked faces fly into the ring while
        // Undo is on offer.
        let likedFaces = decisions.filter { $0.swipe == .like }.map(\.candidate)
        if decisions.count > 1, !likedFaces.isEmpty {
            let id = UUID()
            sendingID = id
            sentLine = Self.summaryLine(
                likes: likedFaces.count, passes: decisions.count - likedFaces.count)
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { sending = likedFaces }
            Task {
                try? await Task.sleep(for: .seconds(5))
                guard sendingID == id else { return }
                withAnimation(.easeInOut(duration: 0.35)) { sending = nil }
            }
        }
        withAnimation(.snappy) { candidates.removeAll { ids.contains($0.id) } }
        held.formUnion(ids)
        for (candidate, swipe) in decisions { decided[candidate.id] = swipe }
        let streakBefore = streak
        if decisions.count == 1, let first = decisions.first {
            streak = first.candidate.suggestion.swipe == first.swipe ? streak + 1 : 0
        }
        let swipes = Held { await self.send(decisions) }
        let undo = {
            guard swipes.undo() else { return }  // too late: already on the dating app
            held.subtract(ids)
            for id in ids { decided[id] = nil }
            streak = streakBefore
            sending = nil
            restore(decisions.map(\.candidate))
        }
        // One swipe in the deck: Undo waits in the header, so nothing covers the bottom of the card. A batch from
        // the grid keeps the toast, with its count.
        if decisions.count == 1, layout != .sorted {
            let pending = PendingUndo(label: Self.toastText(decisions), run: undo)
            withAnimation(.snappy) { lastSwipe = pending }
            Task {
                try? await Task.sleep(for: .seconds(5))
                if lastSwipe?.id == pending.id { withAnimation(.snappy) { lastSwipe = nil } }
            }
        } else {
            toast = Toast(text: Self.toastText(decisions), undo: undo)
        }
    }

    /// The deck's last swipe while it can still be taken back.
    struct PendingUndo: Identifiable {
        let id = UUID()
        /// "Liked Theo", for VoiceOver and the button's label.
        let label: String
        let run: () -> Void
    }

    private func send(_ decisions: [(candidate: SwipeCandidate, swipe: Swipe)]) async {
        var unreached: [SwipeCandidate] = []
        defer {
            if !unreached.isEmpty {
                let text = Self.unreachedText(unreached.map { (name: $0.name, app: $0.app) })
                notice = text
                Task {
                    try? await Task.sleep(for: .seconds(6))
                    if notice == text { withAnimation { notice = nil } }
                }
            }
        }
        for (candidate, swipe) in decisions {
            do {
                if try await !client.swipe(candidateID: candidate.id, swipe) {
                    unreached.append(candidate)
                }
            } catch {
                self.error = "Couldn't send your \(swipe.rawValue) on \(candidate.name). Tap to try again."
                decided[candidate.id] = nil
                restore([candidate])
            }
            held.remove(candidate.id)
        }
    }

    /// Puts candidates back in the server's order, oldest first.
    private func restore(_ back: [SwipeCandidate]) {
        candidates = (candidates + back).sorted { $0.id < $1.id }
    }

    /// The user's answer to the Super Like proposed for a candidate. A spent one is the swipe, so the candidate goes.
    private func answer(_ candidate: SwipeCandidate, approve: Bool) async {
        guard let item = candidate.paidItem else { return }
        if approve { haptic = Haptic(.thud) }
        do {
            if approve {
                if try await client.approve(paidItemID: item.id).status == "spent" {
                    candidates.removeAll { $0.id == candidate.id }
                    decided[candidate.id] = .like
                    toast = Toast(text: "Super Liked \(candidate.name)")
                    return
                }
                notice = "Super Like not spent: \(candidate.app.capitalized) was not reached or the account has none left."
            } else {
                try await client.decline(paidItemID: item.id)
            }
            if let index = candidates.firstIndex(of: candidate) {
                candidates[index].paidItem = nil
            }
            error = nil
        } catch {
            self.error = "Couldn't answer the Super Like. Tap to reload."
        }
    }

    /// "Tinder couldn't be reached for Cleo and 19 others. Saved here: swipe them there by hand.", or per app for a
    /// mixed batch: "Bumble couldn't be reached for Eli, Hinge for Tess. Saved here: …".
    static func unreachedText(_ people: [(name: String, app: String)]) -> String {
        var apps: [String] = []
        for person in people where !apps.contains(person.app) { apps.append(person.app) }
        let parts = apps.enumerated().map { index, app in
            let names = people.filter { $0.app == app }.map(\.name)
            let who = switch names.count {
            case 1: names[0]
            case 2: "\(names[0]) and \(names[1])"
            default: "\(names[0]) and \(names.count - 1) others"
            }
            return index == 0 ? "\(app.capitalized) couldn't be reached for \(who)" : "\(app.capitalized) for \(who)"
        }
        let them = people.count == 1 ? people[0].name : "them"
        return parts.joined(separator: ", ") + ". Saved here: swipe \(them) there by hand."
    }

    static func toastText(_ decisions: [(candidate: SwipeCandidate, swipe: Swipe)]) -> String {
        guard decisions.count == 1, let first = decisions.first else {
            return "Sending " + summaryLine(
                likes: decisions.filter { $0.swipe == .like }.count,
                passes: decisions.filter { $0.swipe == .pass }.count
            ).replacingOccurrences(of: " sent.", with: "")
        }
        return first.swipe == .like ? "Liked \(first.candidate.name)" : "Passed on \(first.candidate.name)"
    }
}

/// "Undo" with a ring that drains over the 5 seconds the deck's last swipe can still be taken back, beside the
/// header's options button: in reach of the thumb's way up, and off the card.
private struct UndoPill: View {
    let pending: SwipeView.PendingUndo
    let undo: () -> Void

    @Environment(\.motionReduced) private var motionReduced
    @State private var left = 1.0

    var body: some View {
        Button(action: undo) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.uturn.backward").font(.system(size: 14, weight: .bold))
                Text("Undo").font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                Circle()
                    .trim(from: 0, to: left)
                    .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 12, height: 12)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Undo: \(pending.label)")
        .id(pending.id)  // a new swipe restarts the ring
        .onAppear {
            guard !motionReduced else { return }
            withAnimation(.linear(duration: 5)) { left = 0 }
        }
    }
}

/// The deck's progress (Stefan's pick over the mockup's three pills): one slim bar, white for likes, grey for passes,
/// amber for answered "not sure" ones, and a legend under it: "♥ 5 liked  ✕ 2 passed  ? 2 to answer   7 of 14".
private struct ProgressStrip: View {
    let batch: [SwipeCandidate]
    let decided: [Int: Swipe]

    var body: some View {
        let likes = decided.values.filter { $0 == .like }.count
        let passes = decided.values.filter { $0 == .pass }.count
        let answered = batch.filter { $0.suggestion == .unsure && decided[$0.id] != nil }.count
        // In the bar, an answered "not sure" shows amber, whichever way it went.
        let barLikes = batch.filter { $0.suggestion != .unsure && decided[$0.id] == .like }.count
        let barPasses = batch.filter { $0.suggestion != .unsure && decided[$0.id] == .pass }.count
        let unsure = batch.filter { $0.suggestion == .unsure && decided[$0.id] == nil }.count
        let total = max(batch.count, 1)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let width = geometry.size.width
                HStack(spacing: 0) {
                    Color.primary.frame(width: width * CGFloat(barLikes) / CGFloat(total))
                    Color.unsure.frame(width: width * CGFloat(answered) / CGFloat(total))
                    Color.secondaryText.frame(width: width * CGFloat(barPasses) / CGFloat(total))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .tertiarySystemFill))
                .clipShape(.capsule)
            }
            .frame(height: 6)
            HStack(spacing: 12) {
                Label("\(likes) liked", systemImage: "heart.fill")
                Label("\(passes) passed", systemImage: "xmark")
                if unsure > 0 {
                    Label("\(unsure) to answer", systemImage: "questionmark").foregroundStyle(Color.unsure)
                }
                Spacer(minLength: 0)
                Text("\(decided.count) of \(batch.count)").monospacedDigit()
            }
            .font(.caption)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.secondaryText)
            .contentTransition(.numericText())
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 30)
        .animation(.snappy, value: decided)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(decided.count) of \(batch.count) done: \(likes) liked, \(passes) passed, \(unsure) to answer")
    }
}

/// The sorted grid's send (mockup H2): the hour mark big in the middle, "7 likes on their way", and the faces flying
/// up into it while Undo is on offer. With Reduce Motion the faces just fade.
private struct SendingView: View {
    let faces: [SwipeCandidate]

    @Environment(\.motionReduced) private var motionReduced
    @State private var flown = false

    /// Where each face starts, around the ring, as fractions of the screen.
    private static let starts: [CGPoint] = [
        .init(x: 0.18, y: 0.12), .init(x: 0.78, y: 0.08), .init(x: 0.45, y: 0.22), .init(x: 0.82, y: 0.32),
        .init(x: 0.14, y: 0.34), .init(x: 0.6, y: 0.04),
    ]

    var body: some View {
        GeometryReader { geometry in
            let ring = CGPoint(x: geometry.size.width / 2, y: geometry.size.height * 0.5)
            ZStack {
                VStack(spacing: 14) {
                    HourMark()
                        .frame(width: 96, height: 96)
                        .accessibilityHidden(true)
                    Text(title).font(.system(size: 28, weight: .semibold, design: .serif))
                    Text("Undo for 5 seconds").font(.subheadline).foregroundStyle(.secondaryText)
                }
                .position(x: ring.x, y: ring.y + 40)
                ForEach(Array(faces.prefix(Self.starts.count).enumerated()), id: \.element.id) { index, face in
                    let start = Self.starts[index]
                    Color.clear
                        .frame(width: 56, height: 74)
                        .overlay {
                            FramedPhoto(url: face.stills.first, window: 1000) {
                                Color(uiColor: .secondarySystemBackground)
                            }
                        }
                        .clipShape(.rect(cornerRadius: 12))
                        .shadow(color: .black.opacity(0.5), radius: 9, y: 5)
                        .rotationEffect(.degrees(index.isMultiple(of: 2) ? -14 : 12))
                        .scaleEffect(flown ? 0.2 : 1)
                        .opacity(flown ? 0 : 1)
                        .position(flown && !motionReduced
                                  ? CGPoint(x: ring.x, y: ring.y - 20)
                                  : CGPoint(x: geometry.size.width * start.x, y: geometry.size.height * start.y + 40))
                        .animation(.easeIn(duration: 0.7).delay(0.4 + Double(index) * 0.18), value: flown)
                        .accessibilityHidden(true)
                }
            }
        }
        .onAppear { flown = true }
    }

    private var title: String {
        let likes = faces.count
        return "\(likes) \(likes == 1 ? "like" : "likes") on their way"
    }
}
