import SwiftUI

/// Swipe copilot: Goodhour's pre-screen calls like, pass or "not sure" for each swipe candidate, and the user
/// decides every one in the Swipe style they chose (ADR 0004): Goodhour deals (a deck, swiped one card at a time) or
/// Goodhour sorts (a grid of its picks, checked and sent together). A swipe waits out the toast before it is sent, so
/// Undo leaves nothing on the dating app. With swiping Off, the tab says how to turn it on.
struct SwipeView: View {
    let client: APIClient

    // shortcut: Tinder is the only app with a connector. Add a picker when a second one can swipe.
    private let app = "tinder"

    @State private var candidates: [SwipeCandidate] = []
    @State private var layout: SwipeLayout?
    @State private var swiping: AutonomyLevel?
    @State private var loaded = false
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

    var body: some View {
        Group {
            if swiping == .off {
                off
            } else if loaded && candidates.isEmpty {
                finished
            } else if layout == .sorted {
                VStack(spacing: 0) {
                    messages.padding(.horizontal, 16)
                    SwipeSorted(candidates: candidates, open: { profile = $0 }, send: decide)
                }
            } else {
                deck
            }
        }
        // On the whole tab, so a swipe's Undo outlives the last card; the deck makes room for it.
        .toast($toast)
        .navigationTitle("Swipe")
        .toolbar {
            if loaded && swiping != .off {
                Button("Find profiles") { findMore() }
                    .disabled(busy)
            }
        }
        .sheet(item: $profile) { candidate in
            MatchProfileView(
                client: client, person: .init(candidate: candidate),
                actions: .swipe(suggested: candidate.suggestion.swipe) { decide([(candidate, $0)]) })
        }
        // Again on every return to the tab: the level or style may have changed under You.
        .task { await refresh() }
        .haptic(haptic)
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
        VStack(alignment: .leading, spacing: 12) {
            messages
            if !batch.isEmpty {
                PileBar(batch: batch, decided: decided)
            }
            let cards = Array(dealt.prefix(2))
            if !cards.isEmpty {
                SwipeDeck(
                    cards: cards,
                    showsLanes: decided.isEmpty || cards[0].suggestion == .unsure,
                    open: { profile = $0 },
                    decide: { candidate, swipe in decide([(candidate, swipe)]) },
                    answer: answer)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, toast == nil ? 8 : 64)
        .animation(.snappy, value: toast == nil)
    }

    // MARK: The end of a batch

    /// When nothing waits: what this batch sent and "Find more profiles", or, before any swipe, how to get some.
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

    private var summary: some View {
        let likes = batch.filter { decided[$0.id] == .like }
        let passes = decided.values.filter { $0 == .pass }.count
        let answered = batch.filter { $0.suggestion == .unsure && decided[$0.id] != nil }.count
        return VStack(spacing: 14) {
            HourMark()
                .frame(width: 64, height: 64)
                .padding(.top, 40)
                .accessibilityHidden(true)
            Text(Self.summaryLine(likes: likes.count, passes: passes))
                .font(.title.weight(.semibold))
                .fontDesign(.serif)
                .multilineTextAlignment(.center)
            if !likes.isEmpty {
                HStack(spacing: -10) {
                    ForEach(likes.prefix(6)) { candidate in
                        Avatar(name: candidate.name, photo: candidate.stills.first, size: 44)
                            .overlay { Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 3) }
                    }
                }
                .accessibilityHidden(true)
            }
            if answered > 0 {
                Text("""
                Goodhour will weigh your \(answered == 1 ? "answer" : "\(answered) answers") when it sorts the \
                next batch.
                """)
                .fontDesign(.serif)
                .foregroundStyle(.secondaryText)
                .multilineTextAlignment(.center)
            }
            Button("Find more profiles") { findMore() }
                .buttonStyle(.primaryCapsule)
                .disabled(busy)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    static func summaryLine(likes: Int, passes: Int) -> String {
        let parts = [likes > 0 ? "\(likes) \(likes == 1 ? "like" : "likes")" : nil,
                     passes > 0 ? "\(passes) \(passes == 1 ? "pass" : "passes")" : nil].compactMap(\.self)
        return parts.joined(separator: " and ") + " sent."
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

    private func refresh() async {
        await load {
            swiping = try await client.autonomy()["swipe"] ?? .off
            layout = try await client.swipeLayout()
            return try await client.swipes()
        }
    }

    private func load(_ fetch: () async throws -> [SwipeCandidate]) async {
        busy = true
        do {
            let fresh = try await fetch().filter { !held.contains($0.id) }
            // Profiles the batch has not seen make a new batch; a reload of the same ones keeps the progress.
            let known = Set(batch.map(\.id))
            if !fresh.allSatisfy({ known.contains($0.id) }) {
                batch = fresh
                decided = [:]
            }
            candidates = fresh
            error = nil
        } catch {
            self.error = "Couldn't load the profiles. Tap to try again."
        }
        busy = false
        loaded = true
    }

    /// Takes the candidates off the screen now and sends the swipes when the toast is gone, unless Undo comes first.
    private func decide(_ decisions: [(candidate: SwipeCandidate, swipe: Swipe)]) {
        let ids = Set(decisions.map(\.candidate.id))
        haptic = Haptic(decisions.contains { $0.swipe == .like } ? .press : .tap)
        withAnimation(.snappy) { candidates.removeAll { ids.contains($0.id) } }
        held.formUnion(ids)
        for (candidate, swipe) in decisions { decided[candidate.id] = swipe }
        let swipes = Held { await self.send(decisions) }
        toast = Toast(text: Self.toastText(decisions)) {
            guard swipes.undo() else { return }  // too late: already on the dating app
            held.subtract(ids)
            for id in ids { decided[id] = nil }
            restore(decisions.map(\.candidate))
        }
    }

    private func send(_ decisions: [(candidate: SwipeCandidate, swipe: Swipe)]) async {
        for (candidate, swipe) in decisions {
            do {
                if try await !client.swipe(candidateID: candidate.id, swipe) {
                    notice = """
                    Saved your \(swipe.rawValue) on \(candidate.name). \(candidate.app.capitalized) could not be \
                    reached: swipe there by hand.
                    """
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

/// The deck's progress: one thin bar per pile Goodhour sorted the batch into (likes, passes, not sure), each as wide
/// as its share and filling as the user gets through it, and "9 of 14" under it.
private struct PileBar: View {
    let batch: [SwipeCandidate]
    let decided: [Int: Swipe]

    private static let piles: [SwipeSuggestion] = [.like, .pass, .unsure]

    var body: some View {
        let counts = Self.piles.map { pile in batch.filter { $0.suggestion == pile } }
        let shown = zip(Self.piles, counts).filter { !$0.1.isEmpty }
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let gaps = CGFloat(max(shown.count - 1, 0)) * 4
                HStack(spacing: 4) {
                    ForEach(shown.indices, id: \.self) { index in
                        let pile = shown[index].0, people = shown[index].1
                        let done = people.filter { decided[$0.id] != nil }.count
                        let width = (geometry.size.width - gaps) * CGFloat(people.count) / CGFloat(max(batch.count, 1))
                        Capsule()
                            .fill(color(pile).opacity(0.25))
                            .overlay(alignment: .leading) {
                                Capsule().fill(color(pile)).frame(width: width * CGFloat(done) / CGFloat(people.count))
                            }
                            .frame(width: width)
                    }
                }
            }
            .frame(height: 5)
            Text(caption(counts))
                .font(.footnote)
                .foregroundStyle(.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption(counts))
        .animation(.snappy, value: decided)
    }

    private func color(_ pile: SwipeSuggestion) -> Color {
        switch pile {
        case .like: .primary
        case .pass: .secondaryText
        case .unsure: DeckCard.unsure
        }
    }

    private func caption(_ counts: [[SwipeCandidate]]) -> String {
        let (likes, passes, unsure) = (counts[0].count, counts[1].count, counts[2].count)
        var line = "\(decided.count) of \(batch.count) · Goodhour would like \(likes), pass \(passes)"
        if unsure > 0 { line += ", and asks about \(unsure)" }
        return line
    }
}

