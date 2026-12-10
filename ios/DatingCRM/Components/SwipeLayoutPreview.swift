import SwiftUI

// What each Swipe style (ADR 0004) looks like, as a small looping picture for setup's "How do you want to swipe?"
// step: the deck (`oneAtATime`, renamed `deck` by the Swipe redesign) and the sorted grid (`list`, renamed `sorted`).
// This file owns that step's tiles. Drawn, not screenshots, so a change to the Swipe tab changes only the two previews below. Stand-in faces are
// painted gradients, the same idea as the demo data. With motion reduced each preview holds still on its first frame.

/// One Swipe layout as a tile: the moving preview, a round check, the name and one short line. A light tick when
/// chosen. Two of these sit side by side in setup's panel.
struct SwipeLayoutChoice: View {
    let layout: SwipeLayout
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button {
            SetupHaptics.choice()
            choose()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                SwipeLayoutPreview(layout: layout)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.primary : Color.secondaryText)
                        .contentTransition(.symbolEffect(.replace))
                    Text(layout.title).font(.subheadline.weight(.semibold))
                }
                Text(layout.shortSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(8)
            .overlay {
                RoundedRectangle(cornerRadius: 22)
                    .strokeBorder(selected ? Color.primary : Color.secondaryText.opacity(0.25), lineWidth: selected ? 2 : 1)
            }
            .contentShape(.rect(cornerRadius: 22))
            .animation(.snappy(duration: 0.2), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(layout.title)
        .accessibilityHint(layout.summary)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Tiles side by side, each the same width and as tall as the tallest, so two tiles stay the same size whatever
/// their text.
struct EqualTiles: Layout {
    var spacing: CGFloat = 10

    private func tileWidth(_ proposal: ProposedViewSize, count: Int) -> CGFloat {
        let width = proposal.width ?? 320
        return max(0, (width - spacing * CGFloat(max(count - 1, 0))) / CGFloat(max(count, 1)))
    }

    private func tileHeight(_ subviews: Subviews, width: CGFloat) -> CGFloat {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = tileWidth(proposal, count: subviews.count)
        return CGSize(width: proposal.width ?? width * CGFloat(subviews.count), height: tileHeight(subviews, width: width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = tileWidth(ProposedViewSize(width: bounds.width, height: nil), count: subviews.count)
        let height = tileHeight(subviews, width: width)
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(x: bounds.minX + CGFloat(index) * (width + spacing), y: bounds.minY),
                proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

/// A small looping picture of one Swipe style: Goodhour's stamped cards swiped away for the deck, a grid of ticked
/// faces sent with a hold for the sorted grid.
struct SwipeLayoutPreview: View {
    let layout: SwipeLayout

    static let height: CGFloat = 150

    var body: some View {
        Group {
            switch layout {
            case .oneAtATime: DeckPreview()
            case .list: SortedPreview()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 16))
        .clipShape(.rect(cornerRadius: 16))
        .accessibilityHidden(true)
    }
}

extension SwipeLayout {
    /// The summary cut to fit a half-width tile.
    var shortSummary: String {
        switch self {
        case .oneAtATime: "One profile at a time with Goodhour's call on it. Swipe to agree or overrule."
        case .list: "Goodhour sorts a batch into likes and passes. Check them, then hold to send."
        }
    }
}

// MARK: - The previews

/// Painted stand-ins for photos: two-tone gradients, no faces.
private enum PreviewFace {
    static let all: [[Color]] = [
        [Color(red: 0.74, green: 0.70, blue: 0.92), Color(red: 0.45, green: 0.40, blue: 0.70)],
        [Color(red: 0.88, green: 0.62, blue: 0.52), Color(red: 0.60, green: 0.34, blue: 0.30)],
        [Color(red: 0.34, green: 0.36, blue: 0.62), Color(red: 0.13, green: 0.13, blue: 0.32)],
        [Color(red: 0.92, green: 0.80, blue: 0.56), Color(red: 0.64, green: 0.50, blue: 0.30)],
        [Color(red: 0.62, green: 0.80, blue: 0.74), Color(red: 0.28, green: 0.48, blue: 0.44)],
        [Color(red: 0.90, green: 0.66, blue: 0.78), Color(red: 0.58, green: 0.32, blue: 0.46)],
    ]

    static func gradient(_ index: Int) -> LinearGradient {
        let colors = all[(index % all.count + all.count) % all.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The deck: pile counters on top, and each card arrives stamped with Goodhour's call in its corner (LIKE top right, PASS top left). The card
/// leans the way of the call, the big stamp and the matching button light, it flies off and the next comes forward.
/// Two likes, then a pass, on repeat.
private struct DeckPreview: View {
    @Environment(\.motionReduced) private var motionReduced

    /// Which stand-in face is on top; also decides the call (every third is a pass).
    @State private var top = 0
    /// How far the top card leans, 0 at rest to 1, toward its call.
    @State private var lean: CGFloat = 0
    /// The top card has left the screen.
    @State private var away = false
    /// The pile counters above the deck: likes, passes.
    @State private var piles = (likes: 0, passes: 0)

    private func likes(_ card: Int) -> Bool { card % 3 != 2 }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let direction: CGFloat = likes(top) ? 1 : -1
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    counter("heart.fill", piles.likes)
                    counter("xmark", piles.passes)
                    counter("questionmark", 0)
                }
                ZStack {
                    card(top + 1, leaning: 0)
                        .scaleEffect(away ? 1 : 0.93)
                        .offset(y: away ? 0 : -5)
                        .opacity(away ? 1 : 0.55)
                    card(top, leaning: lean)
                        .rotationEffect(.degrees(Double(direction * lean) * (away ? 22 : 7)), anchor: .bottom)
                        .offset(x: direction * lean * width * (away ? 1.2 : 0.14))
                        .opacity(away ? 0 : 1)
                }
                HStack(spacing: 8) {
                    button("xmark", lit: lean > 0 && !likes(top))
                    button("star.fill", lit: false)
                    button("heart.fill", lit: lean > 0 && likes(top))
                }
            }
        }
        .task {
            guard !motionReduced else { return }
            while true {
                guard await pause(750) else { return }
                withAnimation(.easeOut(duration: 0.45)) { lean = 1 }
                guard await pause(550) else { return }
                withAnimation(.easeIn(duration: 0.3)) { away = true }
                guard await pause(330) else { return }
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) {
                    if likes(top) { piles.likes += 1 } else { piles.passes += 1 }
                    top += 1
                    lean = 0
                    away = false
                    if top % 9 == 0 { piles = (0, 0) }
                }
            }
        }
    }

    /// One pile counter: what Goodhour's calls you've swiped so far, by pile.
    private func counter(_ symbol: String, _ count: Int) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 6, weight: .bold))
            Text("\(count)").font(.system(size: 8, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
        }
        .foregroundStyle(.secondaryText)
        .padding(.horizontal, 5)
        .frame(height: 13)
        .background(Color(uiColor: .quaternarySystemFill), in: .capsule)
    }

    /// A card with its photo, the name plate on glass, Goodhour's call in the corner and, while it leans, the big
    /// stamp.
    private func card(_ index: Int, leaning: CGFloat) -> some View {
        let like = likes(index)
        return RoundedRectangle(cornerRadius: 12)
            .fill(PreviewFace.gradient(index))
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(.white.opacity(0.9)).frame(width: 34, height: 5)
                    Capsule().fill(.white.opacity(0.55)).frame(width: 52, height: 4)
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.18), in: .rect(cornerRadius: 8))
                .padding(6)
            }
            .overlay(alignment: like ? .topTrailing : .topLeading) {
                Text(like ? "LIKE" : "PASS")
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(like ? Color.hot : Color.black.opacity(0.45), in: .capsule)
                    .padding(6)
                    .opacity(1 - Double(leaning))
            }
            .overlay {
                Image(systemName: like ? "heart.fill" : "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(like ? Color.hot : Color.black.opacity(0.5), in: .circle)
                    .scaleEffect(0.5 + leaning * 0.5)
                    .opacity(Double(leaning))
            }
    }

    private func button(_ symbol: String, lit: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(lit ? Color(uiColor: .systemBackground) : Color.primary)
            .frame(width: 22, height: 22)
            .background(lit ? Color.primary : Color(uiColor: .quaternarySystemFill), in: .circle)
            .scaleEffect(lit ? 1.12 : 1)
    }
}

/// The sorted grid: Goodhour's likes as ticked faces under a "Swipe through" chip, then the white send button fills
/// as it is held and the faces fly off together.
private struct SortedPreview: View {
    @Environment(\.motionReduced) private var motionReduced

    /// From 0 to 1 while the button is held.
    @State private var held: CGFloat = 0
    @State private var sent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "rectangle.stack").font(.system(size: 7, weight: .semibold))
                Capsule().fill(Color.primary.opacity(0.6)).frame(width: 26, height: 4)
            }
            .padding(.horizontal, 6)
            .frame(height: 13)
            .background(Color(uiColor: .quaternarySystemFill), in: .capsule)
            Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<3, id: \.self) { column in
                            face(row * 3 + column)
                        }
                    }
                }
            }
            Capsule()
                .fill(Color.primary.opacity(0.35))
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(Color.primary).frame(width: proxy.size.width * held)
                    }
                }
                .overlay {
                    Capsule().fill(Color(uiColor: .systemBackground).opacity(0.75)).frame(width: 46, height: 4)
                }
                .frame(height: 18)
        }
        .task {
            guard !motionReduced else { return }
            // Out of step with the deck beside it, so the two don't move together.
            guard await pause(400) else { return }
            while true {
                guard await pause(1100) else { return }
                withAnimation(.linear(duration: 0.9)) { held = 1 }
                guard await pause(950) else { return }
                withAnimation(.easeIn(duration: 0.35)) { sent = true }
                guard await pause(700) else { return }
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { held = 0 }
                withAnimation(.easeOut(duration: 0.35)) { sent = false }
            }
        }
    }

    private func face(_ index: Int) -> some View {
        RoundedRectangle(cornerRadius: 7)
            .fill(PreviewFace.gradient(index))
            .overlay(alignment: .topTrailing) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accent)
                    .padding(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Sent: each face lifts away, a little after the one before.
            .offset(y: sent ? -40 : 0)
            .opacity(sent ? 0 : 1)
            .animation(sent ? .easeIn(duration: 0.35).delay(Double(index) * 0.04) : nil, value: sent)
    }
}

/// Waits, and says false once the preview is gone.
private func pause(_ milliseconds: Int) async -> Bool {
    (try? await Task.sleep(for: .milliseconds(milliseconds))) != nil
}
