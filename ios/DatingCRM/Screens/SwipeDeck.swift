import SwiftUI

/// Goodhour deals (the deck, ADR 0004): one card at a time with Goodhour's call on it. Drag right to like, left to
/// pass; a LIKE or NOPE stamp shows only while dragging. Drag up, or tap the name, for the full profile. Tapping the
/// photo's right or left half pages through the photos, each later page with one prompt and the facts. Pass and Like
/// are also round buttons, and a proposed Super Like glows the star and asks once in a bubble.
struct SwipeDeck: View {
    /// The top card first, then the one dealt under it.
    let cards: [SwipeCandidate]
    /// "← Pass   Like →" under the card: on the first card and on cards Goodhour is unsure about.
    var showsLanes = false
    /// Opens the full profile. Nil where the profile cannot open (the deck inside a sheet).
    var open: ((SwipeCandidate) -> Void)?
    let decide: (SwipeCandidate, Swipe) -> Void
    /// Answers the proposed Super Like: approve or decline. Nil: the star stays hidden.
    var answer: ((SwipeCandidate, Bool) async -> Void)?

    @Environment(\.motionReduced) private var motionReduced
    @State private var drag: CGSize = .zero
    @State private var asking = false
    @State private var answering = false
    @State private var haptic: Haptic?

    /// How far a card goes sideways before letting go swipes it.
    private static let threshold: CGFloat = 110

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                if cards.count > 1 {
                    DeckCard(candidate: cards[1])
                        .scaleEffect(0.95)
                        .offset(y: -10)
                        .opacity(0.55)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if let top = cards.first {
                    DeckCard(candidate: top, open: open.map { open in { open(top) } }, stamp: stamp)
                        .id(top.id)
                        .offset(x: drag.width, y: motionReduced ? 0 : drag.height * 0.25)
                        .rotationEffect(.degrees(motionReduced ? 0 : Double(drag.width / 20)), anchor: .bottom)
                        .gesture(dragGesture(top))
                        .accessibilityHint("Swipe right to like, left to pass.")
                        .accessibilityAction(named: "Like") { fling(top, .like) }
                        .accessibilityAction(named: "Pass") { fling(top, .pass) }
                        .tourSpotlight(.swipe)
                }
            }
            .overlay(alignment: .bottom) {
                if asking, let top = cards.first, let item = top.paidItem, answer != nil {
                    superLike(top, item)
                        .padding(10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            if showsLanes {
                HStack {
                    Label("Pass", systemImage: "arrow.left")
                    Spacer()
                    Label { Text("Like") } icon: { Image(systemName: "arrow.right") }
                        .labelStyle(TrailingIcon())
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondaryText)
                .padding(.horizontal, 8)
                .accessibilityHidden(true)
            }
            if let top = cards.first {
                buttons(top)
            }
        }
        .haptic(haptic)
        .onChange(of: cards.first?.id, initial: true) {
            drag = .zero
            // A proposed Super Like asks once, as the card is dealt.
            withAnimation(.snappy) { asking = cards.first?.paidItem != nil && answer != nil }
        }
    }

    /// The stamp while dragging: which way, and how strongly (0 to 1, full at the threshold).
    private var stamp: (swipe: Swipe, strength: Double)? {
        guard abs(drag.width) > 12 else { return nil }
        return (drag.width > 0 ? .like : .pass, min(1, abs(drag.width) / Self.threshold))
    }

    private func dragGesture(_ top: SwipeCandidate) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                // A tick as the card crosses the point where letting go swipes it, either way.
                if (abs(value.translation.width) > Self.threshold) != (abs(drag.width) > Self.threshold) {
                    haptic = Haptic(.tick)
                }
                drag = value.translation
            }
            .onEnded { value in
                let width = value.translation.width, height = value.translation.height
                if abs(width) > Self.threshold || abs(value.predictedEndTranslation.width) > Self.threshold * 2.5 {
                    fling(top, width > 0 ? .like : .pass)
                } else if height < -Self.threshold, abs(width) < Self.threshold, let open {
                    withAnimation(.snappy) { drag = .zero }
                    open(top)
                } else {
                    withAnimation(.spring(duration: 0.35, bounce: 0.3)) { drag = .zero }
                }
            }
    }

    /// Sends the card off the side it was swiped to, then decides. With Reduce Motion it just goes.
    private func fling(_ candidate: SwipeCandidate, _ swipe: Swipe) {
        asking = false
        let decided = {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                decide(candidate, swipe)
                drag = .zero
            }
        }
        guard !motionReduced else { return decided() }
        withAnimation(.easeIn(duration: 0.2)) {
            drag = CGSize(width: swipe == .like ? 600 : -600, height: drag.height)
        } completion: {
            decided()
        }
    }

    private func buttons(_ top: SwipeCandidate) -> some View {
        HStack(spacing: 22) {
            round("Pass", systemImage: "xmark", size: 58, filled: false) { fling(top, .pass) }
            if top.paidItem != nil, answer != nil {
                round(itemName(top.paidItem), systemImage: "star.fill", size: 46, filled: false, tint: .yellow) {
                    withAnimation(.snappy) { asking.toggle() }
                }
                .overlay { Circle().strokeBorder(.yellow, lineWidth: asking ? 2 : 0) }
            }
            round("Like", systemImage: "heart.fill", size: 58, filled: true) { fling(top, .like) }
        }
    }

    private func round(
        _ title: String, systemImage: String, size: CGFloat, filled: Bool, tint: Color = .primary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .bold))
                .frame(width: size, height: size)
                .foregroundStyle(filled ? Color(uiColor: .systemBackground) : tint)
                .background(filled ? Color.primary : Color.clear, in: .circle)
                .glassEffect(filled ? .identity : .regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func itemName(_ item: PaidItem?) -> String {
        (item?.item ?? "super_like").replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// The proposed Super Like (or Rose), asked once in a bubble over the card, with what it costs.
    private func superLike(_ candidate: SwipeCandidate, _ item: PaidItem) -> some View {
        let name = itemName(item)
        return VStack(alignment: .leading, spacing: 8) {
            Label("Worth a \(name)?", systemImage: "star.fill")
                .font(.headline)
                .foregroundStyle(.yellow)
            if !item.reason.isEmpty {
                Text(item.reason).fontDesign(.serif)
            }
            Text(item.cost.map { "It spends one your account holds (\($0))." } ?? "It spends one your account holds.")
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
            HStack(spacing: 8) {
                Button("Not now") { reply(candidate, approve: false) }
                    .buttonStyle(.secondaryCapsule)
                Button(name) { reply(candidate, approve: true) }
                    .buttonStyle(.primaryCapsule)
            }
            .disabled(answering)
        }
        .padding(14)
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

/// The icon after the title: "Like →".
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}

/// One profile as a card: the photo fills it, the name, job, place, distance and app on the photo, and Goodhour's
/// call in a glass panel. Later photo pages show one prompt each and the facts. Always drawn dark, as it sits on a
/// photo.
struct DeckCard: View {
    let candidate: SwipeCandidate
    /// Opens the full profile from the name. Nil: the name does nothing.
    var open: (() -> Void)?
    /// The LIKE or NOPE stamp while the card is dragged.
    var stamp: (swipe: Swipe, strength: Double)?

    @State private var page = 0
    @State private var width: CGFloat = 0

    /// Where Goodhour's "not sure" reads, on the photo's dark gradient.
    static let unsure = Color(light: 0xFFD08A, dark: 0xFFD08A)

    private var pages: Int { max(candidate.stills.count, 1) }
    private var prompts: [MatchProfile.Prompt] { candidate.profile?.prompts ?? [] }
    private var facts: [String] { candidate.profile?.facts ?? [] }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            photo
            LinearGradient(
                stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.4), location: 0.6),
                        .init(color: .black.opacity(0.88), location: 1)],
                startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 10) {
                if page > 0 { laterPage } else { firstPage }
            }
            .padding(16)
        }
        .overlay(alignment: .top) { dots }
        .overlay(alignment: stamp?.swipe == .like ? .topLeading : .topTrailing) { stampView }
        .clipShape(.rect(cornerRadius: 32))
        .contentShape(.rect(cornerRadius: 32))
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
                    Text(candidate.name).font(.largeTitle.weight(.bold))
                    if let age = candidate.age { Text("\(age)").font(.title.weight(.regular)) }
                }
                Text(candidate.longDetails).font(.subheadline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(open == nil)
    }

    private var firstPage: some View {
        Group {
            name
            read
        }
    }

    /// Goodhour's call: the verdict first, then why, and for "not sure" the one question.
    private var read: some View {
        let unsure = candidate.suggestion == .unsure
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                AIMarker(.suggests)
                Text(candidate.suggestion.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(unsure ? Self.unsure : .white)
            }
            if !candidate.reason.isEmpty {
                Text(candidate.reason).font(.subheadline).fontDesign(.serif)
            }
            if let question = candidate.question {
                Text(question).font(.headline).fontDesign(.serif).foregroundStyle(Self.unsure)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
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
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
        }
        name
        if !facts.isEmpty {
            FlowLayout(spacing: 6) {
                ForEach(facts.prefix(5), id: \.self) { fact in
                    Text(fact)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassEffect(.regular, in: .capsule)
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

    @ViewBuilder private var stampView: some View {
        if let stamp {
            Text(stamp.swipe == .like ? "LIKE" : "NOPE")
                .font(.system(size: 34, weight: .heavy))
                .tracking(2)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 4) }
                .rotationEffect(.degrees(stamp.swipe == .like ? -14 : 14))
                .opacity(stamp.strength)
                .padding(28)
                .accessibilityHidden(true)
        }
    }
}
