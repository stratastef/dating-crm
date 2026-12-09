import SwiftUI

/// Goodhour deals (the deck, ADR 0004; mockup H1 in project files swipe-designs/hybrids.png): one card at a time,
/// already stamped with Goodhour's call in its corner (LIKE or PASS, or "? NOT SURE"). Drag right to like, left to
/// pass; under the card the lanes say which way agrees with Goodhour and which overrules it, with the streak of
/// agreements between them. Drag up, or tap the name, for the full profile. Tapping the photo's right or left half
/// pages through the photos, each later page with one prompt and the facts. Pass, Super Like and Like are also
/// round buttons; a proposed Super Like glows the star and asks once in a bubble.
struct SwipeDeck: View {
    /// The top card first, then the one dealt under it.
    let cards: [SwipeCandidate]
    /// Agreements with Goodhour in a row, shown between the lanes from 3 on. Nil: no streak (the check deck).
    var streak: Int?
    /// Opens the full profile. Nil where the profile cannot open (the deck inside a sheet).
    var open: ((SwipeCandidate) -> Void)?
    let decide: (SwipeCandidate, Swipe) -> Void
    /// Answers the proposed Super Like: approve or decline. Nil: the star does nothing.
    var answer: ((SwipeCandidate, Bool) async -> Void)?

    @Environment(\.motionReduced) private var motionReduced
    @State private var drag: CGSize = .zero
    /// The card just swiped, flying off on its own while the next one is already the top card.
    @State private var flying: Flying?
    @State private var asking = false
    @State private var answering = false
    @State private var haptic: Haptic?

    /// How far a card goes sideways before letting go swipes it: a short thumb stroke, not half the screen.
    private static let threshold: CGFloat = 72
    /// A quicker flick than this (points a second, sideways) swipes from wherever it lets go.
    private static let flick: CGFloat = 500
    /// How far up a drag opens the full profile.
    private static let lift: CGFloat = 110

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                // One view per person, kept by id and never swapped for another branch: when the top card goes, the
                // card under it becomes the top one in place, photo loaded, and the swiped one flies off as itself.
                ForEach(Array(shown.enumerated()).reversed(), id: \.element.id) { index, candidate in
                    let flown = flying?.candidate.id == candidate.id ? flying : nil
                    let top = flown == nil && index == (flying == nil ? 0 : 1)
                    let resting = flown == nil && !top
                    DeckCard(
                        candidate: candidate, open: top ? opener(candidate) : nil,
                        dragged: stamp(flown: flown, top: top))
                        // The next card rises as the top one is dragged away, so it is in place when it lands.
                        .scaleEffect(resting ? 0.95 + 0.05 * rise : 1)
                        .opacity(resting ? 0.55 + 0.45 * rise : 1)
                        .offset(offset(flown: flown, top: top))
                        .rotationEffect(.degrees(rotation(flown: flown, top: top)), anchor: .bottom)
                        .gesture(dragGesture(candidate), including: top ? .all : .subviews)
                        .allowsHitTesting(top)
                        .zIndex(flown != nil ? 2 : top ? 1 : 0)
                        .accessibilityHidden(!top)
                        .accessibilityHint("Swipe right to like, left to pass.")
                        .accessibilityAction(named: "Like") { fling(candidate, .like) }
                        .accessibilityAction(named: "Pass") { fling(candidate, .pass) }
                        .transition(.opacity)
                }
            }
            .tourSpotlight(.swipe)
            // The streak straddles the card's bottom edge, out of the way of the name and the read.
            .overlay(alignment: .bottom) {
                if let streak, streak >= 3 {
                    Text("🔥 \(streak) in a row")
                        .font(.footnote.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: .capsule)
                        .background(Color.speaking.opacity(0.3), in: .capsule)
                        .offset(y: 4)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .animation(.snappy, value: streak)
            // Above the lanes and buttons, so a card flying off passes over them.
            .zIndex(1)
            // At the card's top, so the name, details and Goodhour's read stay readable under it.
            .overlay(alignment: .top) {
                if asking, let top = cards.first, let item = top.paidItem, answer != nil {
                    superLike(top, item)
                        .padding(10)
                        .padding(.top, 14)
                        .transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
                }
            }
            if let top = cards.first {
                // The lanes sit either side of the buttons, one row, so the card gets the height.
                ZStack {
                    lanes(top)
                    buttons(top)
                }
            }
        }
        .haptic(haptic)
        .onChange(of: cards.first?.id, initial: true) {
            drag = .zero
            // A proposed Super Like asks once, as the card is dealt.
            withAnimation(.snappy) { asking = cards.first?.paidItem != nil && answer != nil }
        }
    }

    private func opener(_ top: SwipeCandidate) -> (() -> Void)? {
        guard let open else { return nil }
        return { open(top) }
    }

    private struct Flying {
        let candidate: SwipeCandidate
        let swipe: Swipe
        var offset: CGSize
    }

    /// The flying card, if any, then the top card and the one under it.
    private var shown: [SwipeCandidate] {
        let rest = cards.filter { $0.id != flying?.candidate.id }.prefix(2)
        return (flying.map { [$0.candidate] } ?? []) + rest
    }

    /// The big stamp: full on a card flying off, growing with the drag on the top card, none under it.
    private func stamp(flown: Flying?, top: Bool) -> (swipe: Swipe, strength: Double)? {
        if let flown { return (swipe: flown.swipe, strength: 1) }
        return top ? dragged : nil
    }

    private func offset(flown: Flying?, top: Bool) -> CGSize {
        if let flown { return flown.offset }
        if top { return CGSize(width: drag.width, height: motionReduced ? 0 : drag.height * 0.25) }
        return CGSize(width: 0, height: -12 * (1 - rise))
    }

    private func rotation(flown: Flying?, top: Bool) -> Double {
        guard !motionReduced else { return 0 }
        if let flown { return Double(flown.offset.width / 22) }
        return top ? Double(drag.width / 22) : 0
    }

    /// How far the top card is on its way out, 0 to 1: drives the card under it.
    private var rise: Double { min(1, abs(drag.width) / (Self.threshold * 1.6)) }

    /// Which way the card is being dragged, and how far (0 to 1, full at the threshold).
    private var dragged: (swipe: Swipe, strength: Double)? {
        guard abs(drag.width) > 12 else { return nil }
        return (drag.width > 0 ? .like : .pass, min(1, abs(drag.width) / Self.threshold))
    }

    /// "← Overrule" and "Agree →" either side of the buttons for a LIKE card, the other way round for a PASS card, "← Pass  Like →"
    /// when Goodhour is not sure. Right is always Like.
    private func lanes(_ top: SwipeCandidate) -> some View {
        let words: (left: String, right: String) = switch top.suggestion {
        case .like: ("Overrule", "Agree")
        case .pass: ("Agree", "Overrule")
        case .unsure: ("Pass", "Like")
        }
        return ZStack {
            HStack {
                Text("← \(Text(words.left).bold())")
                Spacer()
                Text("\(Text(words.right).bold()) →")
            }
            .font(.footnote)
            .foregroundStyle(.secondaryText)
        }
        .padding(.horizontal, 6)
        // The words swap with the card in one frame: a crossfade drew both sides on top of each other.
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
    }

    private func dragGesture(_ top: SwipeCandidate) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                // A tick as the card crosses the point where letting go swipes it, either way.
                if (abs(value.translation.width) > Self.threshold) != (abs(drag.width) > Self.threshold) {
                    haptic = Haptic(.tick)
                }
                drag = value.translation
            }
            .onEnded { value in
                let width = value.translation.width, height = value.translation.height
                // Velocity, or where the gesture says the finger was heading: either catches a short flick.
                let fast = abs(value.velocity.width) > Self.flick || abs(value.predictedEndTranslation.width) > 150
                let flicked = fast && abs(width) > 24 && (value.predictedEndTranslation.width > 0) == (width > 0)
                if abs(width) > Self.threshold || flicked {
                    fling(top, width > 0 ? .like : .pass)
                } else if height < -Self.lift, abs(width) < Self.threshold, let open {
                    withAnimation(.snappy) { drag = .zero }
                    open(top)
                } else {
                    withAnimation(.spring(duration: 0.35, bounce: 0.3)) { drag = .zero }
                }
            }
    }

    /// Decides at once, so the next card, the lanes, the counters and the toast all move on together, and sends the
    /// card off the side it was swiped to on its own. With Reduce Motion it just goes.
    private func fling(_ candidate: SwipeCandidate, _ swipe: Swipe) {
        guard flying == nil || flying?.candidate.id != candidate.id else { return }
        withAnimation(.easeOut(duration: 0.15)) { asking = false }
        // The drag belongs to the card that leaves: reset in the same frame, so the next card never picks it up.
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            if !motionReduced { flying = Flying(candidate: candidate, swipe: swipe, offset: drag) }
            drag = .zero
        }
        if !motionReduced {
            let out = CGSize(width: swipe == .like ? 640 : -640, height: drag.height + 40)
            withAnimation(.easeIn(duration: 0.24)) {
                flying?.offset = out
            } completion: {
                if flying?.candidate.id == candidate.id { flying = nil }
            }
        }
        withAnimation(.snappy(duration: 0.3)) { decide(candidate, swipe) }
    }

    /// Pass, Super Like and Like as three round buttons. The one being dragged towards grows.
    private func buttons(_ top: SwipeCandidate) -> some View {
        let proposed = top.paidItem != nil && answer != nil
        return HStack(spacing: 22) {
            round("Pass", systemImage: "xmark", filled: false, grows: dragged?.swipe == .pass) { fling(top, .pass) }
            round(itemName(top.paidItem), systemImage: "star", filled: false, tint: .yellow, grows: false) {
                guard proposed else { return }
                withAnimation(.snappy) { asking.toggle() }
            }
            .overlay { Circle().strokeBorder(.yellow, lineWidth: proposed ? 2 : 0) }
            .shadow(color: .yellow.opacity(proposed ? 0.45 : 0), radius: 9)
            round("Like", systemImage: "heart", filled: true, grows: dragged?.swipe == .like) { fling(top, .like) }
        }
    }

    private func round(
        _ title: String, systemImage: String, filled: Bool, tint: Color = .primary, grows: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 19, weight: .bold))
                .frame(width: 46, height: 46)
                .foregroundStyle(filled ? Color(uiColor: .systemBackground) : tint)
                .background(filled ? Color.primary : Color.clear, in: .circle)
                .glassEffect(filled ? .identity : .regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .scaleEffect(grows ? 1.15 : 1)
        .animation(.snappy, value: grows)
        .accessibilityLabel(title)
    }

    private func itemName(_ item: PaidItem?) -> String {
        (item?.item ?? "super_like").replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// The proposed Super Like (or Rose), asked once in a bubble over the card, with what it costs.
    private func superLike(_ candidate: SwipeCandidate, _ item: PaidItem) -> some View {
        let name = itemName(item)
        return VStack(alignment: .leading, spacing: 6) {
            Label("Worth a \(name)?", systemImage: "star")
                .font(.headline)
                .foregroundStyle(.yellow)
            if !item.reason.isEmpty {
                Text(item.reason).font(.subheadline).fontDesign(.serif).lineLimit(2)
            }
            Text(item.cost.map { "Uses one from your account (\($0))." } ?? "Uses one from your account.")
                .font(.subheadline)
                .fontDesign(.serif)
                .foregroundStyle(.secondaryText)
            HStack(spacing: 8) {
                Button("Not now") { reply(candidate, approve: false) }
                    .buttonStyle(.secondaryCapsule)
                Button(name) { reply(candidate, approve: true) }
                    .buttonStyle(.primaryCapsule)
            }
            .disabled(answering)
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .environment(\.colorScheme, .dark)
    }

    private func reply(_ candidate: SwipeCandidate, approve: Bool) {
        guard let answer else { return }
        answering = true
        Task {
            await answer(candidate, approve)
            answering = false
            withAnimation(.snappy) { asking = false }
        }
    }
}

/// One profile as a card: the photo fills it, Goodhour's call stamped in a corner, the name, job, place and distance
/// on the photo, and Goodhour's reason in a glass panel beside the hour mark. When Goodhour is not sure, its reason
/// and question sit in the dashed "Goodhour speaking" bubble instead. Later photo pages show one prompt each and the
/// facts. Always drawn dark, as it sits on a photo.
struct DeckCard: View {
    let candidate: SwipeCandidate
    /// Opens the full profile from the name. Nil: the name does nothing.
    var open: (() -> Void)?
    /// While the card is dragged: the big LIKE or NOPE stamp.
    var dragged: (swipe: Swipe, strength: Double)?

    @State private var page = 0
    @State private var width: CGFloat = 0

    private var pages: Int { max(candidate.stills.count, 1) }
    private var prompts: [MatchProfile.Prompt] { candidate.profile?.prompts ?? [] }
    private var facts: [String] { candidate.profile?.facts ?? [] }

    var body: some View {
        // The photo sets the card's size from what the deck offers, so long fact chips wrap instead of widening it.
        photo
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .overlay {
                LinearGradient(
                    stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.35), location: 0.6),
                            .init(color: .black.opacity(0.88), location: 1)],
                    startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    if page > 0 { laterPage } else { firstPage }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        .overlay(alignment: candidate.suggestion == .pass ? .topLeading : .topTrailing) { cornerStamp }
        .overlay(alignment: dragged?.swipe == .like ? .topLeading : .topTrailing) { dragStamp }
        .overlay(alignment: .top) { dots }
        .clipShape(.rect(cornerRadius: 34))
        .contentShape(.rect(cornerRadius: 34))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onTapGesture { location in
            // Right half: the next photo; left half: the one before.
            let next = location.x > width / 2 ? page + 1 : page - 1
            if (0..<pages).contains(next) { page = next }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Next photo") { page = min(page + 1, pages - 1) }
        .accessibilityAction(named: "Open profile") { open?() }
    }

    @ViewBuilder private var photo: some View {
        if let url = candidate.stills.indices.contains(page) ? candidate.stills[page] : nil {
            Color.clear
                .overlay {
                    FramedPhoto(url: url, window: 1000) { Color(uiColor: .secondarySystemBackground) }
                }
                .clipped()
                .id(url)
                .accessibilityHidden(true)
        } else {
            Text(candidate.name.prefix(1).uppercased())
                .font(.system(size: 96, weight: .semibold, design: .serif))
                .foregroundStyle(.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 60)
                .background(.accentSoft)
                .accessibilityHidden(true)
        }
    }

    private var name: some View {
        Button {
            open?()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(candidate.name).font(.system(size: 30, weight: .bold))
                    if let age = candidate.age { Text("\(age)").font(.system(size: 30)) }
                }
                Text(candidate.longDetails).font(.subheadline).foregroundStyle(.white.opacity(0.9))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Not .disabled: that greys the name and details out in the check deck, where nothing opens.
        .allowsHitTesting(open != nil)
    }

    @ViewBuilder private var firstPage: some View {
        name
        if candidate.suggestion == .unsure {
            question
        } else if !candidate.reason.isEmpty {
            read
        }
    }

    /// Goodhour's reason beside the hour mark, on glass. The stamp in the corner already says like or pass.
    private var read: some View {
        HStack(alignment: .top, spacing: 10) {
            HourMark()
                .frame(width: 20, height: 20)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(candidate.reason).font(.subheadline).fontDesign(.serif)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.black.opacity(0.25), in: .rect(cornerRadius: 18))
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Goodhour suggests \(candidate.suggestion.title): \(candidate.reason)")
    }

    /// Not sure: the reason and the question in Goodhour's dashed bubble.
    private var question: some View {
        Text([candidate.reason, candidate.question].compactMap(\.self).joined(separator: " "))
            .font(.callout)
            .fontDesign(.serif)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .background(.accentSoft.opacity(0.6), in: .rect(cornerRadius: 18))
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(.speaking, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
            .accessibilityLabel("Goodhour isn't sure: \(candidate.reason) \(candidate.question ?? "")")
    }

    @ViewBuilder private var laterPage: some View {
        if prompts.indices.contains(page - 1) {
            let prompt = prompts[page - 1]
            VStack(alignment: .leading, spacing: 4) {
                Text(prompt.question).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                Text(prompt.answer).font(.title3).fontDesign(.serif)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.black.opacity(0.25), in: .rect(cornerRadius: 20))
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 20))
        }
        name
        if !facts.isEmpty {
            FlowLayout(spacing: 6) {
                ForEach(facts.prefix(5), id: \.self) { fact in
                    Text(fact)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: .capsule)
                }
            }
        }
    }

    @ViewBuilder private var dots: some View {
        if pages > 1 {
            HStack(spacing: 4) {
                ForEach(0..<pages, id: \.self) { index in
                    Capsule()
                        .fill(.white.opacity(index == page ? 1 : 0.35))
                        .frame(height: 3)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .accessibilityHidden(true)
        }
    }

    /// Goodhour's call, stamped in the corner before the user does anything: LIKE (top right), PASS (top left), or
    /// "? NOT SURE" in amber. Fades out as the card is dragged and the big stamp takes over.
    private var cornerStamp: some View {
        let unsure = candidate.suggestion == .unsure
        let tint: Color = unsure ? .unsure : .white
        return VStack(spacing: -2) {
                Text(unsure ? "?" : candidate.suggestion == .like ? "LIKE" : "PASS")
                    .font(.system(size: 20, weight: .heavy))
                    .tracking(1)
                Text(unsure ? "NOT SURE" : "GOODHOUR")
                    .font(.system(size: 8, weight: .bold))
                    .tracking(0.8)
            }
            .foregroundStyle(tint.opacity(0.92))
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(tint.opacity(0.8), lineWidth: 2.5) }
            .rotationEffect(.degrees(candidate.suggestion == .pass ? -10 : 10))
            .padding(.horizontal, 18)
            .padding(.top, 26)
            // Fades as the big stamp comes in, instead of vanishing on the first point of the drag.
            .opacity(1 - min(1, (dragged?.strength ?? 0) * 2.5))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var dragStamp: some View {
        if let dragged {
            Text(dragged.swipe == .like ? "LIKE" : "NOPE")
                .font(.system(size: 34, weight: .heavy))
                .tracking(2)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 4) }
                .rotationEffect(.degrees(dragged.swipe == .like ? -14 : 14))
                .opacity(dragged.strength)
                .padding(28)
                .accessibilityHidden(true)
        }
    }
}
