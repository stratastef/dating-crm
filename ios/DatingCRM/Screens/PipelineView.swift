import SwiftUI

/// Where a Pipeline tap goes: the card, on the page it opens on, or on Chat from the long-press menu.
struct PipelineStop: Hashable {
    var card: Card
    var page: CardDetailView.Page?
}

/// The Pipeline: every card grouped by who acts next (ADR 0007), as `GET /pipeline` sends it, each group a rounded
/// group with a one-line explainer. Chips filter by hot leads or app, search is the last chip. A date to rate is
/// rated on the row; a swipe snoozes or archives, a long press opens the chat, moves the stage or archives.
struct PipelineView: View {
    let client: APIClient
    let push: Push
    /// Holds the groups, prefetched at launch, so the tab opens with them.
    let cache: TabCache

    @State private var error: String?
    @State private var path: [PipelineStop] = []
    @State private var query = ""
    @State private var searching = false
    @State private var filter = PipelineFilter.all
    @State private var adding = false
    @State private var connecting = false
    @State private var toast: Toast?
    /// The closed groups, kept between launches, comma-separated. Snoozed and Archived start closed.
    @AppStorage("pipelineCollapsed") private var collapsedList = "snoozed,archived"
    @Environment(\.motionReduced) private var motionReduced

    private var groups: [PipelineGroup] { cache.pipeline ?? [] }
    private var loaded: Bool { cache.pipeline != nil }
    /// A dating app syncs (or drafts) already: the empty Pipeline offers only adding a match by hand.
    private var connected: Bool { cache.you?.apps?.contains { $0.state != .notConnected } ?? false }
    /// A filter or a search opens every group, so nothing it finds is hidden.
    private var narrowed: Bool { filter != .all || !query.isEmpty }

    /// A group as shown: its cards after the filter and the search. Groups left empty are left out.
    private struct Shown: Identifiable {
        let group: PipelineGroup
        let cards: [Card]
        var id: String { group.group }
    }

    private var shown: [Shown] {
        groups.compactMap { group in
            let cards = group.cards.filter { filter.keeps($0) && (query.isEmpty || $0.name.localizedStandardContains(query)) }
            return cards.isEmpty ? nil : Shown(group: group, cards: cards)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if loaded && !groups.isEmpty {
                    PipelineChips(cards: groups.flatMap(\.cards), filter: $filter, query: $query, searching: $searching)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                if let error {
                    InlineError(text: error) { await load() }
                }
                if !loaded && error == nil {
                    SkeletonRows(kind: .card, count: 6)
                }
                ForEach(shown) { entry in
                    let closed = !narrowed && collapsed.contains(entry.group.group)
                    Section {
                        PipelineGroupTitle(group: entry.group, count: entry.cards.count, collapsed: closed) {
                            toggle(entry.group.group)
                        }
                        .tourSpotlight(.pipeline, active: entry.group.group == groups.first?.group)
                        if !closed {
                            ForEach(entry.cards) { card in row(card) }
                        }
                    }
                }
                if loaded && !groups.isEmpty && shown.isEmpty {
                    Text(query.isEmpty ? "No one here right now." : "No one called \u{201C}\(query)\u{201D}.")
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 80)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(12)
            .overlay {
                if loaded && groups.isEmpty && error == nil {
                    EmptyState(
                        "Your matches will line up here, by who's next.",
                        message: "Connect a dating app and Goodhour brings them in. Matching somewhere else? Add one by hand."
                    ) {
                        if connected {
                            Button("Add a match by hand") { adding = true }
                                .buttonStyle(.primaryCapsule)
                        } else {
                            Button("Connect a dating app") { connecting = true }
                                .buttonStyle(.primaryCapsule)
                            Button("Add a match by hand") { adding = true }
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    .padding(.horizontal, Space.xl)
                }
            }
            .navigationTitle("Pipeline")
            .toolbar {
                Button("Add a match", systemImage: "plus") { adding = true }
            }
            .sheet(isPresented: $connecting, onDismiss: { Task { await load() } }) {
                NavigationStack {
                    ConnectedAppsView(client: client)
                        .toolbar { Button("Done") { connecting = false } }
                }
            }
            .sheet(isPresented: $adding) {
                NewCardSheet(client: client) { _ in Task { await load() } }
            }
            .navigationDestination(for: PipelineStop.self) { stop in
                // A change can move the card to another group, so the Pipeline reloads.
                CardDetailView(client: client, card: stop.card, page: stop.page) { _ in Task { await load() } }
            }
            .toast($toast)
            .refreshable { await load() }
            .task { await load() }
            // `DCRM_CARD=7` opens that card on launch, for scripted simulator checks (see `Session.init`).
            .task {
                if let id = ProcessInfo.processInfo.environment["DCRM_CARD"].flatMap(Int.init),
                   let card = try? await client.card(id: id) {
                    path = [PipelineStop(card: card)]
                }
            }
            // A tapped push replaces whatever is open with its card.
            .task(id: push.openedCardID) {
                if let card = await push.takeOpenedCard(from: client) {
                    path = [PipelineStop(card: card)]
                }
            }
        }
    }

    private var collapsed: Set<String> {
        Set(collapsedList.split(separator: ",").map(String.init))
    }

    private func toggle(_ group: String) {
        var closed = collapsed
        if closed.contains(group) { closed.remove(group) } else { closed.insert(group) }
        withAnimation(motionReduced ? .easeInOut(duration: 0.2) : .snappy) {
            collapsedList = closed.sorted().joined(separator: ",")
        }
    }

    private func row(_ card: Card) -> some View {
        PipelineRow(card: card) {
            path.append(PipelineStop(card: card))
        } rate: { value in
            Task { await rate(card, value) }
        }
        // With motion reduced, a card in a new group is a new row: it fades out and in instead of moving.
        .id(motionReduced ? "\(card.pipelineGroup ?? "")-\(card.id)" : "card-\(card.id)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) { swipes(card) }
        .contextMenu { menu(card) }
    }

    /// Swipe left: Archive at the edge, then Snooze (Wake on a snoozed card). An Archived card offers Restore.
    @ViewBuilder
    private func swipes(_ card: Card) -> some View {
        if card.stage == .archived {
            Button("Restore", systemImage: "arrow.uturn.backward") { Task { await move(card, to: card.stageBeforeArchive) } }
                .tint(.gray)
        } else {
            // Not `role: .destructive`: that removes the row at once, before the reload moves it to Archived.
            Button("Archive", systemImage: "archivebox") { Task { await archive(card) } }
                .tint(.red)
            if card.isSnoozed() {
                Button("Wake", systemImage: "alarm") { Task { await snooze(card, until: nil) } }
                    .tint(.gray)
            } else {
                Button("Snooze", systemImage: "moon.zzz") { Task { await snooze(card, until: Self.snoozeEnd()) } }
                    .tint(.gray)
            }
        }
    }

    /// Long press: Open chat, Move stage, Snooze or Wake, and Archive or Restore.
    @ViewBuilder
    private func menu(_ card: Card) -> some View {
        Button("Open chat", systemImage: "bubble.left.and.bubble.right") {
            path.append(PipelineStop(card: card, page: .chat))
        }
        Menu("Move stage", systemImage: "arrow.right.circle") {
            ForEach(Stage.allCases.filter { $0 != .archived && $0 != card.stage }) { stage in
                Button(stage.title) { Task { await move(card, to: stage) } }
            }
        }
        if card.stage != .archived {
            if card.isSnoozed() {
                Button("Wake", systemImage: "alarm") { Task { await snooze(card, until: nil) } }
            } else {
                Button("Snooze 3 days", systemImage: "moon.zzz") { Task { await snooze(card, until: Self.snoozeEnd()) } }
            }
        }
        Divider()
        if card.stage == .archived {
            Button("Restore", systemImage: "arrow.uturn.backward") { Task { await move(card, to: card.stageBeforeArchive) } }
        } else {
            Button("Archive", systemImage: "archivebox", role: .destructive) { Task { await archive(card) } }
        }
    }

    /// When a snooze ends: 9 in the morning, three days from today.
    static func snoozeEnd(now: Date = .now, calendar: Calendar = .current) -> Date {
        let day = calendar.date(byAdding: .day, value: 3, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }

    private func load() async {
        do {
            let loaded = try await client.pipeline()
            withAnimation(motionReduced ? .easeInOut(duration: 0.25) : .spring(duration: 0.5, bounce: 0.25)) {
                cache.pipeline = loaded
            }
            error = nil
        } catch {
            if Task.isCancelled { return }  // the user switched tabs; the next visit loads again
            if loaded && FriendlyError.isOffline(error) { return }  // offline: the status strip says so, and what shows stays
            self.error = "The Pipeline did not load."
        }
    }

    /// A rating from the row's tiles. A good date is the brand moment; a lower one gets no celebration.
    private func rate(_ card: Card, _ value: Int) async {
        var rated = card
        rated.dateRating = value
        if value >= 4 { HourRing.play() }
        do {
            _ = try await client.update(rated)
            toast = Toast(text: "Date with \(card.name) rated \(value)")
            await load()
        } catch {
            self.error = "The rating was not saved. Tap to reload, then rate the date again."
        }
    }

    /// Moves the card to `stage`; false when the server did not take it.
    @discardableResult
    private func move(_ card: Card, to stage: Stage) async -> Bool {
        var moved = card
        moved.stage = stage
        do {
            _ = try await client.update(moved)
            await load()
            return true
        } catch {
            self.error = "\(card.name) was not moved. Tap to reload, then try again."
            return false
        }
    }

    private func archive(_ card: Card) async {
        guard await move(card, to: .archived) else { return }
        toast = Toast(text: "Archived \(card.name)", undo: { Task { await move(card, to: card.stage) } })
    }

    private func snooze(_ card: Card, until: Date?) async {
        do {
            _ = try await client.snooze(cardID: card.id, until: until)
            if let until {
                toast = Toast(
                    text: "Snoozed \(card.name) until \(RelativeTime.day(until))",
                    undo: { Task { await snooze(card, until: nil) } }
                )
            }
            await load()
        } catch {
            self.error = "\(card.name) was not snoozed. Tap to reload, then try again."
        }
    }
}

extension Card {
    /// What the Pipeline row says about the card, from the server's codes; nil for no line. Each group has one
    /// source: the reason, what autopilot is doing, the user's last message, or the next action.
    func pipelineStatus(now: Date = .now, calendar: Calendar = .current) -> String? {
        switch pipelineGroup {
        case "waiting_for_you":
            switch reason {
            case "handover": ["Handover", handoverTrigger.map { HandoverBanner.words($0).short }].compactMap { $0 }.joined(separator: " · ")
            case "draft_in_review": "\(pendingDraft?.kind == .opener ? "Opener" : "Reply") ready in Review"
            case "copied_draft": "Copied draft · not sent yet"
            case "failed_send": "Send failed"
            case "stalled": "Stalled · revive or archive"
            case "overdue": nextAction ?? "Next action overdue"
            case "rate_date": "How was the date?"
            case "your_turn": "Your turn"
            case "opener_due": "Send an opener"
            default: nil
            }
        case "handled_by_autopilot":
            autopilotStatus(now: now, calendar: calendar).map { activity in
                // A planned send ends with why its time; without a reason, like the rest, with the topic.
                let why = autopilotActivity == "planned" ? plannedSend?.timingReason.flatMap { $0.isEmpty ? nil : $0 } : nil
                return [activity, why ?? topic.flatMap { $0.isEmpty ? nil : "talking \($0)" }]
                    .compactMap { $0 }.joined(separator: " · ")
            }
        case "waiting_for_them":
            scheduledSend?.sendAt.map { "Your reply goes out \(RelativeTime.at($0, now: now, calendar: calendar))" }
                ?? lastMessage.map { "You wrote \(RelativeTime.ago($0.sentAt, now: now, calendar: calendar))" }
        case "texting_off_app":
            nextAction.map { action in dueDate.map { "\(action) · \(RelativeTime.day($0, now: now, calendar: calendar))" } ?? action }
                ?? dateRating.map { "Date rated \($0)/5" } ?? "No next action"
        case "snoozed":
            snoozedUntil.map { "Snoozed until \(RelativeTime.day($0, now: now, calendar: calendar))" }
        default:
            dateRating.map { "Date rated \($0)/5" }
        }
    }

    /// What autopilot is doing on the card, in words; nil for an unknown activity.
    private func autopilotStatus(now: Date, calendar: Calendar) -> String? {
        switch autopilotActivity {
        case "writing_opener": "writing an opener"
        case "drafting_reply": "drafting a reply"
        case "planned": plannedSend.flatMap { draft in
            draft.sendAt.map { "\(draft.kind == .opener ? "sends an opener" : "replies") \(RelativeTime.around($0, now: now, calendar: calendar))" }
        }
        case "sent_waiting": lastMessage.map { "sent \(RelativeTime.ago($0.sentAt, now: now, calendar: calendar)), no reply yet" }
        default: nil
        }
    }
}
