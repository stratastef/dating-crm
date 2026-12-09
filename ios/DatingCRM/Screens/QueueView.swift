import SwiftUI
import UIKit

/// Review: the review queue, cleared in a batch, hot leads first. Each item is led by the match's face, with what
/// the user needs to decide on a glass plate over it (ADR 0009). The match's face or name opens the card.
struct QueueView: View {
    let client: APIClient

    @State private var review: ReviewQueue
    @State private var toast: Toast?
    /// For actions that take their item off the screen at once, so the item cannot play it.
    @State private var haptic: Haptic?
    /// The match whose full profile is open, from a tap on their face.
    @State private var profile: Card?
    /// The swipe profile a paid item is for, by candidate ID, from a tap on their face.
    @State private var candidate: Int?
    /// The profile grows out of the tapped item and shrinks back into it.
    @Namespace private var zoom
    /// Scrolled past the title: the floating pill shows.
    @State private var scrolled = false
    /// The user's own action just took out the last item: "All caught up" draws its ring.
    @State private var justCleared = false
    private static let top = "top"

    /// Matches whose move it is, from the Pipeline's "Waiting for them": "All caught up" shows who's writing back.
    var writingBack: [Card] = []
    /// Switches to the Swipe tab, from "All caught up".
    var openSwipe: () -> Void = {}

    /// `review` is the queue `TabCache` prefetched at launch, so the tab opens with it.
    init(client: APIClient, review: ReviewQueue, writingBack: [Card] = [], openSwipe: @escaping () -> Void = {}) {
        self.client = client
        _review = State(initialValue: review)
        self.writingBack = writingBack
        self.openSwipe = openSwipe
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: a lazy stack sizes its items again after a refresh replaces them, and the scroll view's
                // content size changing while it springs back left the items parked below the title (Stefan's video).
                // Review holds a handful of items, so building them all at once costs nothing.
                VStack(spacing: 14) {
                    // The title scrolls away with the list; the pill takes over once it has gone.
                    Text("Review")
                        .font(.largeTitle.bold())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                        .accessibilityAddTraits(.isHeader)
                        .id(Self.top)
                    if let error = review.error {
                        InlineError(text: error) { await review.load() }
                    }
                    if !review.loaded && review.error == nil {
                        ForEach(0..<2, id: \.self) { SkeletonPhotoCard().accessibilityHidden($0 > 0) }
                    }
                    if review.loaded && review.items.isEmpty {
                        CaughtUp(clearedToday: review.clearedToday, animate: justCleared,
                                 writingBack: writingBack, openSwipe: openSwipe)
                            .containerRelativeFrame(.vertical, alignment: .center) { height, _ in height * 0.8 }
                            .tourSpotlight(.review)
                    }
                    ForEach(review.items) { item in
                        Group {
                            // Kinds this version does not know are not shown.
                            if item.kind == "draft" || item.kind == "failed_send", let draft = item.draft {
                                DraftItem(client: client, review: review, item: item, draft: draft) {
                                    haptic = Haptic(.tap)
                                    review.dismiss(item)
                                    toast = Toast(text: "Dismissed the draft for \(item.cardName)") { review.undo(item) }
                                } copied: {
                                    toast = Toast(text: "Copied. Paste it in \(item.datingApp).")
                                } sent: { at in
                                    review.remove(item)
                                    let undo: () -> Void = { Task { await review.undoSend(item) } }
                                    if let at {  // Send at: no Undo wait, so no ring; Undo takes the scheduled send back
                                        toast = Toast(text: "Goes to \(item.cardName) \(RelativeTime.at(at))", undo: undo)
                                    } else {
                                        toast = .sending(to: item.cardName, undo: undo)
                                    }
                                }
                            } else if item.kind == "copied_draft", let draft = item.draft {
                                CopiedDraftItem(item: item, draft: draft) {
                                    haptic = Haptic(.tap)
                                    UIPasteboard.general.string = draft.text
                                    toast = Toast(text: "Copied. Paste it in \(item.datingApp).")
                                } clear: {
                                    haptic = Haptic(.tap)
                                    review.dismiss(item)
                                    toast = Toast(text: "Cleared the draft for \(item.cardName)") { review.undo(item) }
                                }
                            } else if item.kind == "handover", let cardID = item.cardID {
                                HandoverItem(client: client, review: review, item: item, cardID: cardID) {
                                    haptic = Haptic(.tap)
                                    toast = Toast(text: "Copied")
                                }
                            } else if let paidItem = item.paidItem {
                                PaidItemCard(client: client, review: review, item: item, paidItem: paidItem)
                            }
                        }
                        // The guided tour spotlights the first item.
                        .tourSpotlight(.review, active: item.id == review.items.first?.id)
                    }
                }
                .padding(.horizontal, 14)
            }
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top > 44  // the title has scrolled under the status bar
            } action: { _, past in
                withAnimation(.snappy(duration: 0.25)) { scrolled = past }
            }
            .overlay(alignment: .topLeading) {
                if scrolled {
                    TitlePill(count: review.items.count) {
                        withAnimation(.snappy) { proxy.scrollTo(Self.top, anchor: .top) }
                    }
                    .padding(.leading, 12)
                    .padding(.top, 4)
                    .transition(.scale(0.6, anchor: .topLeading).combined(with: .opacity))
                }
            }
        }
        // No navigation bar: the title is in the list and the pill, so scrolling gives the cards the whole screen.
        // The title still names the screen for the Back button of the pages it pushes.
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle("Review")
        .navigationDestination(for: Card.self) { card in
            CardDetailView(client: client, card: card) { _ in }
        }
        // A page of its own, not a sheet: it zooms out of the item's photo, and a swipe back (or down) puts it back.
        .navigationDestination(item: $profile) { card in
            ReviewProfile(client: client, card: card)
                .navigationTransition(.zoom(sourceID: ZoomID.card(card.id), in: zoom))
        }
        // A paid item's profile opens the same way, so every profile in Review looks and moves alike.
        .navigationDestination(item: $candidate) { id in
            CandidateProfile(client: client, candidateID: id)
                .navigationTransition(.zoom(sourceID: ZoomID.candidate(id), in: zoom))
        }
        .environment(\.openProfile) { profile = $0 }
        .environment(\.openCandidate) { candidate = $0 }
        .environment(\.profileZoom, zoom)
        .refreshable {
            // The load has its own task, so a view update during the refresh cannot cancel it.
            await Task { await review.load() }.value
        }
        .task { await review.load() }
        .toast($toast)
        .haptic(haptic)
        // The user cleared the last waiting item: Today's count is at zero.
        .haptic(.done, trigger: review.cleared)
        .onChange(of: review.cleared) { justCleared = true }
        .onChange(of: review.items.isEmpty) { _, empty in
            if !empty { justCleared = false }
        }
    }
}

/// Review with nothing left: the brand moment. The hour ring closes (drawn as the user clears the last item, already
/// closed when the tab opens empty), with how many the user cleared today, who's writing back, and one next step.
struct CaughtUp: View {
    let clearedToday: Int
    /// Draw the ring as it appears (the user just cleared the last item), rather than show it closed.
    let animate: Bool
    let writingBack: [Card]
    let openSwipe: () -> Void

    @Environment(\.motionReduced) private var motionReduced

    var body: some View {
        EmptyState("All caught up.", message: Self.message(clearedToday: clearedToday), centered: true) {
            HourMark(draw: .init(drawn: true, duration: animate && !motionReduced ? 0.6 : 0, delay: 0.15))
                .frame(width: 76, height: 76)
                .padding(.bottom, Space.s)
        } extra: {
            if !writingBack.isEmpty {
                VStack(spacing: Space.s) {
                    HStack(spacing: -10) {
                        ForEach(writingBack.prefix(3)) { card in
                            Avatar(name: card.name, photo: card.leadPhotoUrl, size: 36)
                                .overlay { Circle().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 3) }
                        }
                    }
                    .accessibilityHidden(true)
                    Text(Self.writingBack(writingBack.count))
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                }
            }
        } actions: {
            Button("Open Swipe", action: openSwipe)
                .buttonStyle(.secondaryCapsule)
                .fixedSize()
        }
    }

    static func message(clearedToday: Int) -> String {
        let next = "Goodhour drafts the next replies as they come in."
        return switch clearedToday {
        case 0: next
        case 1: "You cleared 1 today. \(next)"
        default: "You cleared \(clearedToday) today. \(next)"
        }
    }

    static func writingBack(_ count: Int) -> String {
        count == 1 ? "1 match is writing back" : "\(count) matches are writing back"
    }
}

/// The screen's title once it has scrolled away: a small Liquid Glass pill, top left, with how many items wait.
/// A tap scrolls back to the top.
private struct TitlePill: View {
    let count: Int
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 6) {
                Text("Review").font(.subheadline.bold())
                if count > 0 {
                    Text("\(count)")
                        .font(.caption.bold())
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.red, in: .capsule)
                }
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .frame(minHeight: 44)
        .accessibilityLabel(count > 0 ? "Review, \(count) waiting" : "Review")
        .accessibilityHint("Scrolls to the top")
    }
}

private extension QueueItem {
    /// Where the user pastes a copied draft: "Hinge".
    var datingApp: String { card.map { $0.app.capitalized } ?? "the dating app" }
}

extension EnvironmentValues {
    /// Opens a match's full profile: set by `QueueView`, called by a tap on the face of an item.
    @Entry var openProfile: (Card) -> Void = { _ in }
    /// Opens the swipe profile a paid item is for, by candidate ID.
    @Entry var openCandidate: (Int) -> Void = { _ in }
    /// Where the profile's zoom starts: each item's photo is a source (`ZoomID`).
    @Entry var profileZoom: Namespace.ID? = nil
}

/// Which item a profile zooms out of.
private enum ZoomID: Hashable {
    case card(Int), candidate(Int)
}

/// A match's full profile, pushed from Review. Open chat pushes their card on top, so Back returns to the profile.
private struct ReviewProfile: View {
    let client: APIClient
    let card: Card

    @State private var chat: Card?

    var body: some View {
        MatchProfileView(client: client, person: .init(card: card), actions: .reply { chat = card }, inline: true)
            .navigationBarTitleDisplayMode(.inline)  // the page's header says the name
            .navigationDestination(item: $chat) { card in
                CardDetailView(client: client, card: card) { _ in }
            }
    }
}

/// A face filling the item, with the plate on Liquid Glass over its lower part: the one place glass sits on
/// content (ADR 0009). Tapping the face opens the full profile: `MatchProfileView` for a match, or `open` for a
/// paid item.
private struct PhotoCard<Plate: View>: View {
    let name: String
    let photo: URL?
    var card: Card? = nil
    /// For a paid item: the swipe profile it is for.
    var candidateID: Int? = nil
    @ViewBuilder let plate: Plate

    /// The open height above the plate, where the face is framed.
    private static var window: CGFloat { 250 }
    @Environment(\.openProfile) private var openProfile
    @Environment(\.openCandidate) private var openCandidate
    @Environment(\.profileZoom) private var zoom

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { plate }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background {
                // The fill keeps the plate's text at 4.5:1 over any photo, so plates use `.primary` text only.
                // Glass on the background, not the content: glass would make the black Send capsule grey.
                RoundedRectangle(cornerRadius: 24)
                    .fill(Color(uiColor: .systemBackground).opacity(0.72))
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
            }
            .padding(10)
            .padding(.top, Self.window - 10)  // the face shows above the plate
            .background { FacePhoto(name: name, photo: photo, window: Self.window) }
            .clipShape(.rect(cornerRadius: 30))
            .zoomSource(id: card.map { ZoomID.card($0.id) } ?? candidateID.map { ZoomID.candidate($0) }, in: zoom)
            // Over the face only, so the plate's buttons and the draft keep their own taps.
            .overlay(alignment: .top) { face }
    }

    /// The face above the plate, as a tap target that opens the profile.
    @ViewBuilder private var face: some View {
        if let card {
            Button { openProfile(card) } label: { FaceTarget() }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name)'s profile")
                .accessibilityHint("Opens the full profile")
        } else if let candidateID {
            Button { openCandidate(candidateID) } label: { FaceTarget() }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name)'s profile")
        }
    }
}

private extension View {
    /// The start of the profile's zoom, for an item with a card.
    @ViewBuilder func zoomSource(id: ZoomID?, in namespace: Namespace.ID?) -> some View {
        if let id, let namespace {
            matchedTransitionSource(id: id, in: namespace) { $0.clipShape(.rect(cornerRadius: 30)) }
        } else {
            self
        }
    }
}

/// The tappable area over a `PhotoCard`'s face: clear, the height of the face above the plate.
private struct FaceTarget: View {
    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 200)
            .contentShape(.rect)
    }
}

/// The match's name, which opens the card, and the hot-lead badge.
private struct ItemHeader: View {
    let item: QueueItem
    var name: String? = nil

    var body: some View {
        AdaptiveStack(spacing: 8) {
            Group {
                if let card = item.card {
                    NavigationLink(value: card) {
                        Text(name ?? item.cardName)
                            .multilineTextAlignment(.leading)  // a link's label centers a name that wraps
                    }
                    .accessibilityHint("Opens the card")
                } else {
                    Text(name ?? item.cardName)
                }
            }
            .font(.title2.bold())
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            if item.hot {
                // On the soft accent: the accent alone is under 4.5:1 on glass.
                Badge(.hot)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(.accentSoft, in: .capsule)
            }
        }
    }
}

/// The match's message, quoted.
private struct Quote: View {
    let message: QuotedMessage

    var body: some View {
        Text("“\(message.body)”").lineLimit(6)
    }
}

/// A pending draft, with the action named for its effect (ADR 0003): Send where the app can send it, Copy where
/// it cannot. Its suggested send time shows in the draft, with Send at next to Send. A failed send shows the same
/// way, with Retry and Copy.
private struct DraftItem: View {
    let client: APIClient
    let review: ReviewQueue
    let item: QueueItem
    let dismiss: () -> Void
    let copied: () -> Void
    /// After Send (nil) or Send at (the time).
    let sent: (Date?) -> Void

    @State private var draft: Draft
    @State private var text: String
    @State private var busy = false
    @State private var haptic: Haptic?

    init(
        client: APIClient, review: ReviewQueue, item: QueueItem, draft: Draft,
        dismiss: @escaping () -> Void, copied: @escaping () -> Void, sent: @escaping (Date?) -> Void
    ) {
        self.client = client
        self.review = review
        self.item = item
        self.dismiss = dismiss
        self.copied = copied
        self.sent = sent
        _draft = State(initialValue: draft)
        _text = State(initialValue: draft.text)
    }

    /// It denies being AI and the user has not changed it: neither sent nor copied until they do.
    private var waitsForEdit: Bool { draft.deniesAI && text == draft.text }

    private var failed: Bool { item.kind == "failed_send" }

    /// When Send at would send it: a pending draft the app can send, with its suggested time still ahead.
    private var sendAt: Date? { failed || waitsForEdit || !draft.sendable ? nil : draft.suggestedSendAt }

    var body: some View {
        PhotoCard(name: item.cardName, photo: item.card?.leadPhotoUrl, card: item.card) {
            ItemHeader(item: item)
            AdaptiveStack {
                Text("\(draft.kind == .opener ? "Opener" : "Reply") on \(item.datingApp)")
                if let message = item.message {
                    TimeAgoText(date: message.sentAt)
                }
            }
            .font(.subheadline)
            if let message = item.message {
                Quote(message: message)
            }
            Inset {
                AIMarker(.draft)
                TextField("Draft", text: $text, axis: .vertical)
                    .lineLimit(2...)
                if !failed {
                    SuggestedSendTime(draft: draft)
                }
            }
            if waitsForEdit {
                Text("\(Image(systemName: "exclamationmark.triangle")) It says you're not an AI. Edit it before you send it.")
            }
            if failed {
                // The app's error may have come after the message reached the match.
                Text("\(Image(systemName: "exclamationmark.triangle")) Sending failed. It may still have reached \(item.datingApp), so check the chat before you send it again.")
            }
            Group {
                if let sendAt {
                    // Three capsules side by side where they fit (the default text size); else Send at goes above.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { secondary; sendAtButton(sendAt); primary }
                        VStack(spacing: 8) {
                            sendAtButton(sendAt)
                            AdaptiveStack(spacing: 8) { secondary; primary }
                        }
                    }
                } else {
                    AdaptiveStack(spacing: 8) { secondary; primary }
                }
            }
            .disabled(busy)
        }
        .haptic(haptic)
    }

    @ViewBuilder private var secondary: some View {
        if failed {
            Button("Copy") { act(send: false) }
                .buttonStyle(.secondaryCapsule)
        } else {
            Button("Dismiss", action: dismiss)
                .buttonStyle(.secondaryCapsule)
        }
    }

    @ViewBuilder private var primary: some View {
        // A failed send the app cannot retry now offers Copy only.
        if !waitsForEdit, draft.sendable || !failed {
            Button(failed ? "Retry" : draft.sendable ? "Send" : "Copy") { act(send: draft.sendable) }
                .buttonStyle(.primaryCapsule)
                .disabled(text.isEmpty)
        }
    }

    private func sendAtButton(_ at: Date) -> some View {
        SendAtButton(at: at) { act(send: true, at: at) }
            .disabled(text.isEmpty)
    }

    private func act(send: Bool, at: Date? = nil) {
        busy = true
        haptic = Haptic(send ? .press : .tap)
        Task {
            defer { busy = false }
            do {
                if text != draft.text {
                    draft = try await client.saveEdit(draftID: draft.id, text: text)
                    if draft.deniesAI { return }  // the edit still denies it: the reason shows again
                }
                if send {
                    try await client.sendDraft(draftID: draft.id, at: at)
                    sent(at)
                } else {
                    UIPasteboard.general.string = draft.text
                    _ = try await client.copy(draftID: draft.id)
                    copied()
                    await review.load()  // it waits on as a copied draft
                }
                review.error = nil
            } catch {
                if send { haptic = Haptic(.fail) }
                review.error = error.friendly
            }
        }
    }
}

/// A draft the user copied. It waits until their message shows up in the chat, or they clear it (ADR 0003).
private struct CopiedDraftItem: View {
    let item: QueueItem
    let draft: Draft
    let copyAgain: () -> Void
    let clear: () -> Void

    var body: some View {
        PhotoCard(name: item.cardName, photo: item.card?.leadPhotoUrl, card: item.card) {
            ItemHeader(item: item)
            Text("Copied for \(item.datingApp), not sent yet")
            Inset {
                Text(draft.text)
                SuggestedSendTime(draft: draft)  // when to paste it
            }
            if draft.deniesAI {
                Text("\(Image(systemName: "exclamationmark.triangle")) It says you're not an AI. Clear it and write another.")
            }
            AdaptiveStack(spacing: 8) {
                Button("Clear", action: clear)
                    .buttonStyle(.secondaryCapsule)
                if !draft.deniesAI {
                    Button("Copy again", action: copyAgain)
                        .buttonStyle(.primaryCapsule)
                }
            }
        }
    }
}

private struct HandoverItem: View {
    let client: APIClient
    let review: ReviewQueue
    let item: QueueItem
    let cardID: Int
    let copied: () -> Void

    @State private var busy = false
    @State private var haptic: Haptic?

    var body: some View {
        PhotoCard(name: item.cardName, photo: item.card?.leadPhotoUrl, card: item.card) {
            ItemHeader(item: item)
            // The symbol inline, not a Label's icon column, which takes a third of the width at accessibility sizes.
            Text("\(Image(systemName: "hand.raised")) \(HandoverBanner.reason(item.triggers ?? []))")
            if let message = item.message {
                Quote(message: message)
            }
            if let suggestions = item.suggestions, !suggestions.isEmpty {
                Inset {
                    AIMarker(.suggests)
                    ForEach(suggestions, id: \.self) { suggestion in
                        HStack {
                            Text(suggestion).frame(maxWidth: .infinity, alignment: .leading)
                            Button("Copy", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = suggestion
                                copied()
                            }
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("Copy “\(suggestion)”")
                        }
                    }
                }
            }
            AdaptiveStack(spacing: 8) {
                Button("Hand back") { change(takeOver: false) }
                    .buttonStyle(.secondaryCapsule)
                Button("Take over") { change(takeOver: true) }
                    .buttonStyle(.primaryCapsule)
            }
            .disabled(busy)
        }
        .haptic(haptic)
    }

    /// Either way the handover no longer waits in Review.
    private func change(takeOver: Bool) {
        busy = true
        haptic = Haptic(takeOver ? .press : .tap)
        Task {
            defer { busy = false }
            do {
                if takeOver {
                    try await client.takeOver(cardID: cardID)
                } else {
                    try await client.handBack(cardID: cardID)
                }
                review.remove(item)
                review.error = nil
            } catch {
                review.error = error.friendly
            }
        }
    }
}

/// A paid item the server proposes to spend. Nothing is spent until the user approves.
private struct PaidItemCard: View {
    let client: APIClient
    let review: ReviewQueue
    let item: QueueItem
    let paidItem: PaidItem

    @State private var busy = false
    @State private var approvals = 0
    @Environment(\.openCandidate) private var openCandidate

    var body: some View {
        PhotoCard(name: paidItem.name, photo: paidItem.photoUrl, candidateID: paidItem.candidateID) {
            ItemHeader(item: item, name: paidItem.name)
            AdaptiveStack {
                Label(paidItem.title, systemImage: "star.circle")
                if let cost = paidItem.cost {
                    Text(cost)
                }
            }
            .font(.subheadline.weight(.semibold))
            if !paidItem.reason.isEmpty {
                Text(paidItem.reason)
            }
            if let candidateID = paidItem.candidateID {
                Button("See \(paidItem.name)'s profile", systemImage: "person.crop.rectangle") { openCandidate(candidateID) }
                    .frame(minHeight: 44)
            }
            AdaptiveStack(spacing: 8) {
                Button("Decline") { answer(approve: false) }
                    .buttonStyle(.secondaryCapsule)
                Button("Approve") { answer(approve: true) }
                    .buttonStyle(.primaryCapsule)
            }
            .disabled(busy)
        }
        .haptic(.thud, trigger: approvals)
    }

    private func answer(approve: Bool) {
        busy = true
        if approve { approvals += 1 }
        Task {
            defer { busy = false }
            do {
                if approve {
                    if try await client.approve(paidItemID: paidItem.id).status != "spent" {
                        // It no longer waits on the server, so only the message stays until the next refresh.
                        review.error = "Not spent: the app was not reached or the account has none left."
                        return
                    }
                } else {
                    try await client.decline(paidItemID: paidItem.id)
                }
                review.remove(item)
                review.error = nil
            } catch {
                review.error = error.friendly
            }
        }
    }
}

/// The profile a paid item is for, in `MatchProfileView` as a page like a match's, once it is found among the
/// waiting swipe candidates.
private struct CandidateProfile: View {
    let client: APIClient
    let candidateID: Int

    @State private var candidate: SwipeCandidate?
    @State private var error: String?

    var body: some View {
        Group {
            if let candidate {
                MatchProfileView(client: client, person: .init(candidate: candidate), inline: true)
            } else if let error {
                InlineError(text: error) { await load() }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            // The profile waits for a swipe as long as the paid item waits, so it is among the waiting ones.
            candidate = try await client.swipes().first { $0.id == candidateID }
            error = candidate == nil ? "This profile no longer waits for a swipe." : nil
        } catch {
            self.error = error.friendly
        }
    }
}
