import SwiftUI

/// One card, as three pages side by side that the user swipes between: Chat, the match's full profile
/// (`MatchProfileView`), and Details. The navigation bar shows the match's face and name over three dots for the
/// pages named just under the bar (`PageTabs`); a tap on a name shows that page. Nothing else in the bar opens another
/// view.
///
/// Chat is a clean messenger: a short intro (face, name, how they matched, View profile, Open in the dating app),
/// the conversation as bubbles and the handover banner at its end. A pending draft sits in the thread as the user's
/// next bubble, dashed (`DraftBubble`): a tap edits it in place, a long press offers tone rewrites, Write another,
/// Why this reply, the match's persona, Send, Copy and Dismiss. The composer (`DraftComposer`) docks a slim bar under
/// it, or the whole dock for planned, scheduled, copied and failed sends. Write another shows takes as dashed
/// bubbles to pick from.
///
/// Details is rounded groups: the Next up card (`NextUp`: the plan, how the date went, or where the chat stands), the
/// next action when Next up is not the plan, the stage track, the rated date, notes and the match read; edits save as
/// the user makes them. The card opens on Chat in Matched and Chatting and on Details from Number swapped on.
struct CardDetailView: View {
    enum Page: Int, CaseIterable {
        case chat, profile, details

        var title: String {
            switch self {
            case .chat: "Chat"
            case .profile: "Profile"
            case .details: "Details"
            }
        }
    }

    let client: APIClient
    let onSaved: (Card) -> Void

    @State private var saved: Card
    @State private var card: Card
    @State private var messages: [Message] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var saveError: String?
    /// The When sheet for the plan's day, and iOS's new-event sheet for Add to Calendar.
    @State private var pickingDay = false
    @State private var addingToCalendar = false
    /// The user cleared the plan's day: typing in the next action does not fill it in again.
    @State private var dayCleared = false
    /// Next up as it was when the user started typing a next action, so the field does not jump into the plan card.
    @State private var heldNextUp: NextUp?
    @FocusState private var nextActionFocused: Bool
    /// A Next up offer is writing its draft.
    @State private var drafting = false
    @State private var toast: Toast?
    @State private var needsVoice = false
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var handoverFired = 0
    @State private var page: Page
    /// The draft bubble's frame while it is edited, so a tap anywhere else ends the edit.
    @State private var draftFrame: CGRect = .zero
    /// The docked draft's text as the user edits it, in the bubble or the composer.
    @State private var draftText = ""
    @State private var editingDraft = false
    @FocusState private var draftFocused: Bool
    /// Write another: the draft and its new takes, while the user picks one; and the one picked.
    @State private var takes: [Draft]?
    @State private var picked: Int?
    @State private var rewriting = false
    @State private var rewriteError: String?
    @State private var request: DraftComposer.Request?
    @State private var showsWhy = false
    /// How Goodhour writes to this match; nil when the server has no personas.
    @State private var persona: PersonaState?

    /// `page` opens the card on that page; nil opens it where its stage says.
    init(client: APIClient, card: Card, page: Page? = nil, onSaved: @escaping (Card) -> Void) {
        self.client = client
        self.onSaved = onSaved
        _saved = State(initialValue: card)
        _card = State(initialValue: card)
        _page = State(initialValue: page ?? (card.stage.chatsInApp ? .chat : .details))
    }

    var body: some View {
        TabView(selection: $page) {
            chat.tag(Page.chat)
            MatchProfileView(client: client, person: .init(card: card), inline: true)
                .tag(Page.profile)
            details.tag(Page.details)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        // Under the bar, not in it: the face, name and tabs together are taller than a navigation bar, and in the
        // bar they ran up under the status bar and down onto the page.
        .safeAreaBar(edge: .top) {
            PageTabs(page: $page)
                .frame(maxWidth: .infinity)
                .padding(.top, Space.xs)
                .padding(.bottom, Space.s)
        }
        // On the pager, not on the chat page, like the tabs above. Inside a page the bar was the pager's scroll
        // content, so the tab bar's scroll edge effect blurred it into a grey smear (Copy unreadable) on the phone.
        .safeAreaBar(edge: .bottom) {
            if page == .chat {
                composer
            }
        }
        .onChange(of: page) { if page != .chat && editingDraft { toggleEditing() } }
        .navigationTitle(card.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button { showProfile(page == .chat) } label: {
                    VStack(spacing: 1) {
                        Avatar(name: card.name, photo: card.leadPhotoUrl, size: 28)
                        Text(card.name)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(card.name), \(page.title)")
                .accessibilityHint(page == .chat ? "Shows their profile" : "Shows the chat")
                .accessibilityAdjustableAction { direction in
                    let next = page.rawValue + (direction == .increment ? 1 : -1)
                    if let shown = Page(rawValue: next) { withAnimation { page = shown } }
                }
            }
        }
        .sheet(isPresented: $showsWhy) {
            if let draft = inlineDraft {
                WhyThisReply(client: client, card: card, draft: draft, persona: persona)
            }
        }
        .navigationDestination(isPresented: $needsVoice) { VoiceView(client: client) }
        // On the whole card, not the Details page: swiping to Chat keeps the debounce, leaving saves at once.
        .autosave(Edits(card), saved: Edits(saved)) { await save($0) }
        .task { await load() }
        .task { persona = try? await client.persona(cardID: card.id) }
        .haptic(.alert, trigger: handoverFired)
        .haptic(.tick, trigger: editingDraft) { _, editing in editing }
    }

    /// "Chatting on Tinder, matched 3d ago".
    private var caption: String {
        "\(card.stage.title) on \(card.app.capitalized)" + (card.createdAt.map { ", matched \(RelativeTime.ago($0))" } ?? "")
    }

    /// The top of the chat: the face, the name and age, how they matched, View profile and Open in the dating app.
    private var intro: some View {
        VStack(spacing: 4) {
            Avatar(name: card.name, photo: card.leadPhotoUrl, size: 64)
            Text(card.profile?.age.map { "\(card.name), \($0)" } ?? card.name)
                .font(.title3.bold())
                .padding(.top, 4)
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Button("View profile") { showProfile(true) }
                if DatingAppLink.supports(card.app) {
                    // Opens the match in the dating app: its chat where the app takes a link to it, else the app.
                    Button("Open in \(card.app.capitalized)", systemImage: "arrow.up.right") {
                        Task { await DatingAppLink.open(app: card.app, externalID: card.externalId) }
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(IntroButtonStyle())
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    /// The pending draft the chat shows as the user's next bubble. None while autopilot plans a send or the user
    /// scheduled one: the composer docks those whole.
    private var inlineDraft: Draft? {
        guard card.plannedSend == nil, card.scheduledSend == nil, let first = card.drafts?.first,
              first.status == "pending" else { return nil }
        return first
    }

    private var chat: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                intro
                if let error {
                    ErrorRow(text: error) { await load() }
                }
                if !loaded && error == nil {
                    SkeletonBubbles()
                }
                if loaded && messages.isEmpty {
                    Text("No messages yet")
                        .fontDesign(.serif)
                        .foregroundStyle(.secondaryText)
                        .padding(.vertical, 20)
                }
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    // A time over the first message, and over each that came an hour or more after the last.
                    if index == 0 || message.sentAt.timeIntervalSince(messages[index - 1].sentAt) >= 3600 {
                        Text("\(RelativeTime.day(message.sentAt)) \(message.sentAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondaryText)
                            .padding(.top, 8)
                    }
                    Bubble(message: message, name: card.name, last: index == messages.count - 1)
                }
                if let handover = card.handover {
                    HandoverBanner(
                        client: client, card: card, handover: handover,
                        message: messages.last { $0.sender == .them && $0.handover?.isEmpty == false },
                        copied: { toast = Toast(text: "Copied") }, changed: reload
                    )
                    .padding(.top, 8)
                }
                if let takes {
                    takesInThread(takes)
                } else if let draft = inlineDraft {
                    draftBubble(draft)
                }
                if rewriting {
                    ProgressView("Writing…")
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, 4)
                }
                if let rewriteError {
                    ErrorRow(text: rewriteError) { self.rewriteError = nil }
                }
            }
            .padding(14)
            .coordinateSpace(.named(Self.thread))
            .contentShape(.rect)
            // Simultaneous, so a tap on a link or button outside the draft still does its own thing too.
            .simultaneousGesture(
                SpatialTapGesture(coordinateSpace: .named(Self.thread)).onEnded { tap in
                    if !draftFrame.contains(tap.location) { toggleEditing() }
                },
                isEnabled: editingDraft
            )
        }
        // Opens on the newest message (`load()` scrolls there), and stays there when the composer changes size. A
        // short chat sits at the bottom, on the composer, like a messenger's, not under the top with a gap below it.
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .defaultScrollAnchor(.bottom, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .toast($toast)
    }

    /// The chat's bottom bar: the draft composer, or Keep the old one and Use this while the user picks a take.
    @ViewBuilder private var composer: some View {
        if let takes {
            takesBar(takes)
        } else {
            DraftComposer(
                client: client, card: card, text: $draftText, toast: $toast, needsVoice: $needsVoice, reload: reload,
                sent: loadAfterSend,
                inline: .init(editing: editingDraft, edit: toggleEditing, writeAnother: { Task { await writeAnother() } }),
                request: request
            )
        }
    }

    /// The pending draft as the user's next bubble: a tap edits it in place, a long press offers the rest.
    @ViewBuilder private func draftBubble(_ draft: Draft) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            if editingDraft {
                DraftBubble {
                    TextField("Draft", text: $draftText, axis: .vertical)
                        .focused($draftFocused)
                        .onAppear { draftFocused = true }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.thread)) } action: { draftFrame = $0 }
            } else {
                DraftBubble { Text(draftText.isEmpty ? draft.text : draftText) }
                    .onTapGesture(perform: toggleEditing)
                    .contextMenu { draftMenu(draft) }
                    .accessibilityHint("Tap to edit. Touch and hold for more.")
            }
            DraftCaption(draft: draft)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
        .padding(.top, 6)
        .disabled(rewriting)
    }

    /// The long press on the draft bubble: tone chips, then what to do with this draft, then the match's persona.
    @ViewBuilder private func draftMenu(_ draft: Draft) -> some View {
        ControlGroup {
            ForEach(["Shorter", "Funnier", "Warmer", "Bolder"], id: \.self) { tone in
                Button(tone) { Task { await rewrite(draft, tone: tone.lowercased()) } }
            }
        }
        Section {
            Button("Edit text", systemImage: "pencil", action: toggleEditing)
            Button("Write another", systemImage: "arrow.clockwise") { Task { await writeAnother() } }
            Button("Why this reply", systemImage: "sparkles") { showsWhy = true }
        }
        Section {
            if draft.sendable && !draft.deniesAI {
                Button("Send now", systemImage: "arrow.up") { request = .init(kind: .send) }
                if let at = draft.suggestedSendAt {
                    Button("Send at \(at.formatted(date: .omitted, time: .shortened))", systemImage: "clock") {
                        request = .init(kind: .sendAt)
                    }
                }
            }
            if !draft.deniesAI {
                Button("Copy", systemImage: "doc.on.doc") { request = .init(kind: .copy) }
            }
        }
        if let persona {
            Section("Every draft for \(card.name)") { personaMenu(persona) }
        }
        Section {
            Button("Dismiss draft", systemImage: "xmark", role: .destructive) { request = .init(kind: .dismiss) }
        }
    }

    /// The persona holds for every future draft of the match, so it reads "This match", unlike the tone chips.
    @ViewBuilder private func personaMenu(_ persona: PersonaState) -> some View {
        Menu {
            Button {
                Task { await setPersona(nil) }
            } label: {
                if persona.automatic { Label("Automatic", systemImage: "checkmark") } else { Text("Automatic") }
            }
            ForEach(persona.options, id: \.name) { option in
                Button {
                    Task { await setPersona(option.name) }
                } label: {
                    if !persona.automatic && persona.persona == option.name {
                        Label(option.name.capitalized, systemImage: "checkmark")
                    } else {
                        Text(option.name.capitalized)
                    }
                    Text(option.description)
                }
            }
        } label: {
            Label("This match: \(persona.persona?.capitalized ?? "Automatic")\(persona.automatic ? " (auto)" : "")",
                  systemImage: "theatermasks")
        }
        if let suggested = persona.suggested, suggested != persona.persona {
            Button {
                Task { await setPersona(suggested) }
            } label: {
                Label("Claude suggests \(suggested)", systemImage: "sparkles")
                if let why = persona.suggestedReason, !why.isEmpty { Text(why) }
            }
        }
    }

    /// Write another: the draft and its takes as dashed bubbles. A tap picks one.
    private func takesInThread(_ takes: [Draft]) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text("\(Image(systemName: "sparkles")) Pick one")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondaryText)
            ForEach(takes) { take in
                let chosen = take.id == picked
                Button { picked = take.id } label: {
                    DraftBubble(chosen: chosen) { Text(take.text).multilineTextAlignment(.leading) }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
        .padding(.top, 6)
    }

    private func takesBar(_ takes: [Draft]) -> some View {
        HStack(spacing: 8) {
            Button("Keep the old one") { Task { await keep(takes.first?.id, of: takes) } }
                .buttonStyle(.secondaryCapsule)
            Button("Use this") { Task { await keep(picked, of: takes) } }
                .buttonStyle(.primaryCapsule)
        }
        .disabled(rewriting)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    private static let thread = "thread"

    private func showProfile(_ shown: Bool) {
        withAnimation { page = shown ? .profile : .chat }
    }

    private func toggleEditing() {
        editingDraft.toggle()
        draftFocused = editingDraft
    }

    /// Saves the user's edit first, so a rewrite starts from what they see.
    private func savedEdit(_ draft: Draft) async throws {
        if !draftText.isEmpty && draftText != draft.text {
            _ = try await client.saveEdit(draftID: draft.id, text: draftText)
        }
    }

    /// A tone chip: the draft rewritten in that tone replaces it.
    private func rewrite(_ draft: Draft, tone: String) async {
        rewriting = true
        defer { rewriting = false }
        do {
            try await savedEdit(draft)
            _ = try await client.rewrite(draftID: draft.id, tone: tone, replace: true)
            rewriteError = nil
            editingDraft = false
            await reload()
        } catch {
            rewriteError = "No rewrite was written. Tap to close, then try again."
        }
    }

    /// Write another: two new takes next to the draft, to pick from.
    private func writeAnother() async {
        guard let draft = inlineDraft, !rewriting else { return }
        rewriting = true
        defer { rewriting = false }
        do {
            try await savedEdit(draft)
            let new = try await client.rewrite(draftID: draft.id, count: 2)
            editingDraft = false
            takes = [draft] + new
            picked = draft.id
            rewriteError = nil
        } catch {
            rewriteError = "No other takes were written. Tap to close, then try again."
        }
    }

    /// Keeps one take (the old draft or the picked one) and dismisses the others.
    private func keep(_ id: Int?, of takes: [Draft]) async {
        guard let id else { return }
        rewriting = true
        defer { rewriting = false }
        for take in takes where take.id != id {
            try? await client.dismiss(draftID: take.id)
        }
        self.takes = nil
        picked = nil
        await reload()
    }

    private func setPersona(_ name: String?) async {
        do {
            persona = try await client.setPersona(cardID: card.id, name: name)
        } catch {
            toast = Toast(text: "The persona did not change. Try again.")
        }
    }

    private var details: some View {
        let state = heldNextUp ?? NextUp.of(card)
        return ScrollView {
            VStack(spacing: Space.m) {
                if let error {
                    ErrorRow(text: error) { await load() }
                }
                switch state {
                case .plan: planCard
                case .rate: rateCard
                case .chat: chatCard
                case .nothing: EmptyView()
                }
                if state != .plan {
                    nextActionGroup
                }
                VStack(alignment: .leading, spacing: 0) {
                    StageTrack(card: card, stage: stage)
                    failure(\.stage)
                }
                .detailsGroup()
                if state != .rate && card.dateRating != nil {
                    ratedDateGroup
                }
                VStack(alignment: .leading, spacing: 2) {
                    GroupLabel("Notes")
                    GrowingField(label: "Notes", prompt: "Add something to remember about \(card.name)", text: $card.notes)
                    failure(\.notes)
                }
                .detailsGroup()
                ReadSection(client: client, cardID: card.id)
            }
            .padding(.horizontal, 14)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xl)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .scrollDismissesKeyboard(.immediately)
        .toast($toast)
        .onChange(of: nextActionFocused) { heldNextUp = nextActionFocused ? NextUp.of(card) : nil }
        .sheet(isPresented: $pickingDay) {
            WhenSheet(found: PlanDate.find(in: card.nextAction ?? ""), day: card.dueDate) { day in
                card.dueDate = day
                dayCleared = false
            }
        }
        .sheet(isPresented: $addingToCalendar) {
            if let day = card.dueDate {
                AddToCalendar(title: calendarTitle, day: day, time: planTime) { addingToCalendar = false }
                    .ignoresSafeArea()
            }
        }
    }

    /// Next up when the next action is set: it as the headline, its day and time, Goodhour's offer, Add to Calendar
    /// and Done.
    private var planCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupLabel(title: "Next up") {
                if let due = card.dueDate {
                    Text(RelativeTime.due(due)).fontWeight(.regular)
                }
            }
            TextField("Next action", text: nextAction, prompt: Text("What to do next"), axis: .vertical)
                .font(.title3.weight(.semibold))
                .submitLabel(.done)
                .focused($nextActionFocused)
            failure(\.nextAction)
            planChips
            failure(\.dueDate)
            if let offer = planOffer {
                OfferRow(offer: offer, busy: drafting)
            }
            CardActions {
                if card.dueDate != nil {
                    Button { addingToCalendar = true } label: {
                        Label("Add to Calendar", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity)
                    }
                    Divider()
                }
                Button {
                    card.nextAction = nil
                    card.dueDate = nil
                } label: {
                    Label("Done", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .accessibilityHint("Clears the next action")
            }
        }
        .detailsGroup()
    }

    /// The day chip, and the time the next action names when it is on that day.
    private var planChips: some View {
        HStack(spacing: 8) {
            DateChip(day: card.dueDate, pick: { pickingDay = true }, clear: {
                card.dueDate = nil
                dayCleared = true
            })
            if let time = planTime {
                Label(time.formatted(date: .omitted, time: .shortened), systemImage: "clock").chip()
            }
        }
    }

    /// The time of day the next action's words name, on the plan's day; nil when they name none.
    private var planTime: Date? {
        guard let due = card.dueDate, let found = PlanDate.find(in: card.nextAction ?? ""), found.hasTime else { return nil }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: found.date)
        return Calendar.current.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: due)
    }

    private var calendarTitle: String {
        let plan = card.nextAction ?? ""
        return plan.localizedCaseInsensitiveContains(card.name) ? plan : "\(plan) with \(card.name)"
    }

    /// The plan's one offer: the waiting draft, or a confirm for a date that is still ahead.
    private var planOffer: NextUpOffer? {
        if let waiting = draftOffer { return waiting }
        guard card.stage == .dateSet, let due = card.dueDate, RelativeTime.daysFrom(.now, to: due) >= 0 else { return nil }
        return NextUpOffer(text: "Write \(card.name) a quick confirm for the date?", button: "Draft it") {
            await draft(.confirmDate)
        }
    }

    /// A draft already waits: the offer opens it instead of writing another.
    private var draftOffer: NextUpOffer? {
        guard inlineDraft != nil else { return nil }
        return NextUpOffer(text: "A message for \(card.name) is waiting", button: "See draft") {
            withAnimation { page = .chat }
        }
    }

    /// Next up after the date: how it went, its note, and one next step.
    private var rateCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupLabel(title: card.dateRating == nil ? "How was it?" : "The date") {
                if let day = card.dueDate ?? card.reached(.dated) {
                    Text(RelativeTime.day(day)).fontWeight(.regular)
                }
            }
            Text(dateTitle).font(.title3.weight(.semibold))
            RatingRow(rating: rating)
            failure(\.dateRating)
            GrowingField(label: "Date note", prompt: "What stood out", text: dateNote)
                .padding(.horizontal, 12)
                .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 12))
            failure(\.dateNote)
            if let offer = rateOffer {
                OfferRow(offer: offer, busy: drafting)
            }
        }
        .detailsGroup()
    }

    private var dateTitle: String {
        if let plan = card.nextAction, !plan.isEmpty { return plan }
        return "Your date with \(card.name)"
    }

    /// After a rating: a second date for a good one, Archive for a bad one.
    private var rateOffer: NextUpOffer? {
        if let waiting = draftOffer { return waiting }
        guard let rated = card.dateRating else { return nil }
        if isGoodRating(rated) {
            return NextUpOffer(text: "Ask \(card.name) for a second date?", button: "Draft it") { await draft(.secondDate) }
        }
        if rated <= 2 && card.stage != .archived {
            return NextUpOffer(text: "Not again? Archive \(card.name).", button: "Archive") { card.stage = .archived }
        }
        return nil
    }

    /// A good date, as the server defines it (`is_good_date`: 4 or 5).
    private func isGoodRating(_ rating: Int) -> Bool { rating >= 4 }

    /// The date's rating once the Next up card has moved on to a new plan: the same tiles and note, in their own group.
    private var ratedDateGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupLabel("The date")
            RatingRow(rating: rating)
            GrowingField(label: "Date note", prompt: "What stood out", text: dateNote)
            failure(\.dateNote)
        }
        .detailsGroup()
    }

    /// Next up while there is no plan: the last message, whose turn, and what autopilot or the user has planned.
    private var chatCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let last = card.lastMessage {
                GroupLabel(title: last.sender == .them ? "Your turn" : "Their turn") {
                    Text(RelativeTime.since(last.sentAt)).fontWeight(.regular)
                }
                Text(last.body)
                    .lineLimit(3)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(
                        last.sender == .them ? Color(uiColor: .tertiarySystemFill) : Color.primary.opacity(0.12),
                        in: .rect(cornerRadius: 18)
                    )
                    .frame(maxWidth: .infinity, alignment: last.sender == .them ? .leading : .trailing)
                    .accessibilityLabel("\(last.sender == .them ? card.name : "You"): \(last.body)")
            } else {
                GroupLabel("Chat")
            }
            if let status = chatStatus {
                Label(status.text, systemImage: status.icon)
                    .font(.subheadline)
                    .foregroundStyle(status.needsYou ? Color.accent : Color.secondaryText)
            }
            CardActions {
                Button { withAnimation { page = .chat } } label: {
                    Label("Open chat", systemImage: "bubble.left").frame(maxWidth: .infinity)
                }
            }
        }
        .detailsGroup()
    }

    /// What happens next in the chat, in one line: a handover first, then what is planned or waiting.
    private var chatStatus: (text: String, icon: String, needsYou: Bool)? {
        if card.handover == .pending { return ("Autopilot stopped. It needs you.", "hand.raised", true) }
        if card.handover == .takenOver { return ("You took this chat over.", "hand.raised", false) }
        if let planned = card.plannedSend, let at = planned.sendAt {
            return ("Autopilot replies \(RelativeTime.around(at))", "paperplane", false)
        }
        if let scheduled = card.scheduledSend, let at = scheduled.sendAt {
            return ("Your message goes out \(RelativeTime.at(at))", "clock", false)
        }
        if inlineDraft != nil { return ("A draft is waiting for you", "pencil", true) }
        return nil
    }

    /// The next action on its own, while Next up shows something else: a field, and its day once it has words.
    private var nextActionGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            GroupLabel("Next action")
            TextField("Next action", text: nextAction, prompt: Text("Add next action"), axis: .vertical)
                .submitLabel(.done)
                .focused($nextActionFocused)
                .frame(minHeight: 30)
            failure(\.nextAction)
            if !(card.nextAction ?? "").isEmpty {
                planChips
                failure(\.dueDate)
            }
        }
        .detailsGroup()
    }

    /// Writes the offer's draft, then shows it on Chat. No style profile yet opens the voice questionnaire.
    private func draft(_ aim: DraftAim) async {
        drafting = true
        defer { drafting = false }
        do {
            _ = try await client.writeDraft(cardID: card.id, aim: aim)
            await reload()
            withAnimation { page = .chat }
        } catch let refused as APIError where refused.status == 409 {
            needsVoice = true
        } catch {
            toast = Toast(text: "No draft was written. Try again.")
        }
    }

    /// A rating. Rating a Date set card whose day has passed moves it to Dated and ends the plan: it happened.
    private var rating: Binding<Int?> {
        Binding {
            card.dateRating
        } set: { rated in
            if NextUp.dateHasPassed(card) {
                card.stage = .dated
                card.nextAction = nil
                card.dueDate = nil
            }
            card.dateRating = rated
        }
    }

    // An empty field means "no next action", which the server stores as null.
    // Typing a day ("Thursday 7pm") fills an empty due day, unless the user cleared it; the words stay the user's.
    private var nextAction: Binding<String> {
        Binding {
            card.nextAction ?? ""
        } set: { typed in
            // A vertical field types a newline on return: take it as Done.
            if typed.contains("\n") {
                nextActionFocused = false
                card.nextAction = typed.replacing("\n", with: " ").trimmingCharacters(in: .whitespaces)
            } else {
                card.nextAction = typed.isEmpty ? nil : typed
            }
            if card.dueDate == nil, !dayCleared, let found = PlanDate.find(in: typed),
               RelativeTime.daysFrom(.now, to: found.date) >= 0 {
                card.dueDate = Calendar.current.startOfDay(for: found.date)
            }
        }
    }

    private var dateNote: Binding<String> {
        Binding(get: { card.dateNote ?? "" }, set: { card.dateNote = $0 })
    }

    /// The save error, under a field whose edit the server does not have yet.
    @ViewBuilder private func failure<Value: Equatable>(_ field: KeyPath<Edits, Value>) -> some View {
        if let saveError, Edits(card)[keyPath: field] != Edits(saved)[keyPath: field] {
            ErrorRow(text: saveError) { await save(Edits(card)) }
        }
    }

    /// The stage as the user picks it. Picking Date set plays the hour at once, before the save.
    private var stage: Binding<Stage> {
        Binding {
            card.stage
        } set: { picked in
            if picked == .dateSet && card.stage != .dateSet { HourRing.play() }
            card.stage = picked
        }
    }

    private func load() async {
        do {
            let fresh = try await client.card(id: card.id)
            messages = try await client.messages(cardID: card.id)
            take(fresh)
            error = nil
        } catch {
            self.error = "The card did not load. Check your connection, then tap to try again."
        }
        loaded = true
        position.scrollTo(edge: .bottom)
    }

    /// After the server changed the card: a list behind it may need to move it.
    private func reload() async {
        await load()
        onSaved(saved)
    }

    /// After a Send. The worker sends once Undo's 5 seconds are over, so the card reloads until the message is in
    /// the chat.
    private func loadAfterSend() async {
        let before = messages.count
        await reload()  // the draft leaves the composer
        // shortcut: gives up after 12 seconds; a slower send shows on the next visit. Refresh on a push if it lags.
        for _ in 0..<4 {
            try? await Task.sleep(for: .seconds(3))
            await load()
            if messages.count > before { break }
        }
        onSaved(saved)
    }

    /// Takes the server's copy of the card. Details edits it does not have yet stay; everything else is the server's.
    private func take(_ fresh: Card) {
        // What happened while the card is open; the first load only shows how it already was.
        if loaded {
            if fresh.handover == .pending && card.handover != .pending { handoverFired += 1 }
            if fresh.stage == .dateSet && card.stage != .dateSet { HourRing.play() }  // Full autopilot set the date
        }
        let edits = Edits(card)
        let unsaved = edits != Edits(saved)
        saved = fresh
        card = fresh
        if unsaved { edits.apply(to: &card) }
    }

    private func save(_ edits: Edits) async {
        var changed = saved
        edits.apply(to: &changed)
        do {
            take(try await client.update(changed))
            saveError = nil
            onSaved(saved)
        } catch {
            if !Task.isCancelled {
                saveError = "Not saved. Check your connection, then tap to try again."
            }
        }
    }
}

/// What the Details page edits. The autosave compares these, not the whole card, whose summary only the server sets.
private struct Edits: Equatable {
    var stage: Stage
    var notes: String
    var nextAction: String?
    var dueDate: Date?
    var dateRating: Int?
    var dateNote: String?

    init(_ card: Card) {
        (stage, notes, nextAction, dueDate, dateRating, dateNote) =
            (card.stage, card.notes, card.nextAction, card.dueDate, card.dateRating, card.dateNote)
    }

    func apply(to card: inout Card) {
        (card.stage, card.notes, card.nextAction, card.dueDate, card.dateRating, card.dateNote) =
            (stage, notes, nextAction, dueDate, dateRating, dateNote)
    }
}

/// One message: the match's on the left on the fill, the user's on the right in the label color. Under a message
/// autopilot sent alone, the Autopilot marker; under the last one, how long ago it was sent.
private struct Bubble: View {
    let message: Message
    let name: String
    let last: Bool

    var body: some View {
        let mine = message.sender == .me
        VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
            Text(message.body)
                .foregroundStyle(mine ? Color(uiColor: .systemBackground) : Color.primary)
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(mine ? Color.primary : Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 20))
            if message.sentByAutopilot || last {
                AdaptiveStack(spacing: 6) {
                    if message.sentByAutopilot {
                        AIMarker(.autopilot)
                    }
                    if last {
                        Text(RelativeTime.ago(message.sentAt))
                            .font(.footnote)
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(mine ? .leading : .trailing, 48)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mine ? "You" : name): \(message.body)")
        .accessibilityValue(
            [message.sentByAutopilot ? AIMarker.Kind.autopilot.spokenLabel : nil, last ? RelativeTime.ago(message.sentAt) : nil]
                .compactMap(\.self).joined(separator: ", "))
    }
}

/// The chat intro's capsules: View profile and Open in the dating app.
private struct IntroButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
