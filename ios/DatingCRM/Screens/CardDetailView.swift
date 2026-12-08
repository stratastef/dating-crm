import SwiftUI

/// One card, as Chat or Details; the toolbar's info button switches between them. The navigation bar shows the
/// match's face and name, which open their full profile (`MatchProfileView`), a page beside the card: a swipe left shows it.
///
/// Chat is a clean messenger: a short intro (face, name, how they matched, View profile), the conversation as
/// bubbles and the handover banner at its end. A pending draft sits in the thread as the user's next bubble, dashed
/// (`DraftBubble`): a tap edits it in place, a long press offers tone rewrites, Write another, Why this reply, the
/// match's persona, Send, Copy and Dismiss. The composer (`DraftComposer`) docks a slim bar under it, or the whole
/// dock for planned, scheduled, copied and failed sends. Write another shows takes as dashed bubbles to pick from.
///
/// Details holds the match's face as a header, then the stage, next action, due date, notes, the date's rating and
/// note, and the match read; edits save as the user makes them. The card opens on Chat in Matched and Chatting and on
/// Details from Number swapped on.
struct CardDetailView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case chat = "Chat", details = "Details"

        var id: Self { self }
    }

    let client: APIClient
    let onSaved: (Card) -> Void

    @State private var saved: Card
    @State private var card: Card
    @State private var tab: Tab
    @State private var messages: [Message] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var saveError: String?
    @State private var askForRating = false
    @State private var toast: Toast?
    @State private var needsVoice = false
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var handoverFired = 0
    /// 0 the chat or details, 1 the match's profile beside it.
    @State private var page = 0
    /// The draft bubble's frame while it is edited, so a tap anywhere else ends the edit.
    @State private var draftFrame: CGRect = .zero
    /// How much of the header the name plate covers, so the face is framed above it.
    @State private var plateHeight: CGFloat = 0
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

    init(client: APIClient, card: Card, onSaved: @escaping (Card) -> Void) {
        self.client = client
        self.onSaved = onSaved
        _saved = State(initialValue: card)
        _card = State(initialValue: card)
        _tab = State(initialValue: card.stage.chatsInApp ? .chat : .details)
    }

    var body: some View {
        TabView(selection: $page) {
            Group {
                switch tab {
                case .chat: chat
                case .details: details
                }
            }
            .tag(0)
            MatchProfileView(client: client, person: .init(card: card), inline: true)
                .tag(1)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .navigationTitle(card.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button { showProfile(page == 0) } label: {
                    VStack(spacing: 1) {
                        Avatar(name: card.name, photo: card.leadPhotoUrl, size: 30)
                        Text("\(card.name) \(Image(systemName: "chevron.right"))")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(card.name)'s profile")
            }
            if DatingAppLink.supports(card.app) {
                ToolbarItem(placement: .primaryAction) {
                    // Opens the match in the dating app: its chat where the app takes a link to it, else the app.
                    Button {
                        Task { await DatingAppLink.open(app: card.app, externalID: card.externalId) }
                    } label: {
                        Label("Open in \(card.app.capitalized)", systemImage: "arrow.up.right")
                            .labelStyle(.titleAndIcon)
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(tab == .chat ? "Details" : "Chat", systemImage: tab == .chat ? "info.circle" : "bubble.left") {
                    tab = tab == .chat ? .details : .chat
                }
            }
        }
        .sheet(isPresented: $showsWhy) {
            if let draft = inlineDraft {
                WhyThisReply(client: client, card: card, draft: draft, persona: persona)
            }
        }
        .navigationDestination(isPresented: $needsVoice) { VoiceView(client: client) }
        .onChange(of: card.stage) {
            askForRating = card.needsDateRating
        }
        .sheet(isPresented: $askForRating) {
            DateRatingSheet(name: card.name) { rating, note in
                card.dateRating = rating
                card.dateNote = note
            }
        }
        // On the whole card, not the Details tab: switching to Chat keeps the debounce, leaving saves at once.
        .autosave(Edits(card), saved: Edits(saved)) { await save($0) }
        .task { await load() }
        .task { persona = try? await client.persona(cardID: card.id) }
        .sensoryFeedback(.alert, trigger: handoverFired)
        .sensoryFeedback(.selection, trigger: editingDraft) { _, editing in editing }
    }

    private static let headerHeight: CGFloat = 340

    /// The match's face filling the header, with name, stage, dating app and how long since they matched on glass.
    private var header: some View {
        FacePhoto(name: card.name, photo: card.leadPhotoUrl, window: Self.headerHeight - plateHeight)
            .frame(height: Self.headerHeight)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.name).font(.title.bold())
                    Text(caption).font(.subheadline)
                }
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background {
                    // As on Review's plates: the fill keeps `.primary` text at 4.5:1 over any photo.
                    RoundedRectangle(cornerRadius: 20)
                        .fill(Color(uiColor: .systemBackground).opacity(0.72))
                        .glassEffect(.regular, in: .rect(cornerRadius: 20))
                }
                .padding(14)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { plateHeight = $0 }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
    }

    /// "Chatting on Tinder, matched 3d ago".
    private var caption: String {
        "\(card.stage.title) on \(card.app.capitalized)" + (card.createdAt.map { ", matched \(RelativeTime.ago($0))" } ?? "")
    }

    /// The top of the chat: the face, the name and age, how they matched, and View profile.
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
            Button("View profile") { showProfile(true) }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
                .buttonStyle(.plain)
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
        // Opens on the newest message (`load()` scrolls there), and stays there when the composer changes size.
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .toast($toast)
        .safeAreaBar(edge: .bottom) {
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
        if shown && editingDraft { toggleEditing() }
        withAnimation { page = shown ? 1 : 0 }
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
        List {
            header
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            if let error {
                ErrorRow(text: error) { await load() }
            }
            Section {
                Picker("Stage", selection: stage) {
                    ForEach(Stage.allCases) { Text($0.title).tag($0) }
                }
                .frame(minHeight: 44)
                failure(\.stage)
            }
            Section {
                GrowingField(label: "Next action", prompt: "What to do next", text: nextAction)
                failure(\.nextAction)
                Toggle("Due date", isOn: hasDueDate)
                    .frame(minHeight: 44)
                if let dueDate = card.dueDate {
                    DatePicker("Due", selection: Binding(get: { dueDate }, set: { card.dueDate = $0 }), displayedComponents: .date)
                        .frame(minHeight: 44)
                }
                failure(\.dueDate)
            } header: {
                Text("Next action").foregroundStyle(Color.primary)
            }
            Section {
                GrowingField(label: "Notes", prompt: "What to remember about them", text: $card.notes)
                failure(\.notes)
            } header: {
                Text("Notes").foregroundStyle(Color.primary)
            }
            if card.dateRating != nil || card.needsDateRating {
                RatingPicker(title: "The date", rating: $card.dateRating)
                Section {
                    failure(\.dateRating)
                    GrowingField(label: "Date note", prompt: "What stood out", text: dateNote)
                    failure(\.dateNote)
                } header: {
                    Text("Date note").foregroundStyle(Color.primary)
                }
            }
            ReadSection(client: client, cardID: card.id)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    // An empty field means "no next action", which the server stores as null.
    private var nextAction: Binding<String> {
        Binding(get: { card.nextAction ?? "" }, set: { card.nextAction = $0.isEmpty ? nil : $0 })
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

    private var hasDueDate: Binding<Bool> {
        Binding(
            get: { card.dueDate != nil },
            set: { card.dueDate = $0 ? Calendar.current.startOfDay(for: .now) : nil }
        )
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

/// What the Details tab edits. The autosave compares these, not the whole card, whose summary only the server sets.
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
