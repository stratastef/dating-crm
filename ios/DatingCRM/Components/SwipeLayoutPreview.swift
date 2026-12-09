import SwiftUI

// What each Swipe layout (ADR 0004) looks like, as a small looping picture for setup's "How do you want to swipe?"
// step. Drawn, not screenshots, so a change to the Swipe tab changes only the two previews below. Stand-in faces are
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

/// A small looping picture of one Swipe layout: a card leaving left or right for one at a time, rows accepted in one
/// tap for the list.
struct SwipeLayoutPreview: View {
    let layout: SwipeLayout

    static let height: CGFloat = 150

    var body: some View {
        Group {
            switch layout {
            case .oneAtATime: OneAtATimePreview()
            case .list: ListPreview()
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
        case .oneAtATime: "One person at a time. Pass or Like, then the next."
        case .list: "Everyone at once, suggestions picked. Accept all in one tap."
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
    ]

    static func gradient(_ index: Int) -> LinearGradient {
        let colors = all[(index % all.count + all.count) % all.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A gray bar standing in for a line of text.
private struct TextBar: View {
    var width: CGFloat
    var opacity = 0.35

    var body: some View {
        Capsule().fill(Color.secondaryText.opacity(opacity)).frame(width: width, height: 5)
    }
}

/// One at a time: a card leans toward Like (or Pass), its button lights up, the card flies off and the next one comes
/// forward. Two likes, then a pass, on repeat.
private struct OneAtATimePreview: View {
    @Environment(\.motionReduced) private var motionReduced

    /// Which stand-in face is on top.
    @State private var top = 0
    /// -1 leaning to Pass, 1 leaning to Like, 0 at rest.
    @State private var lean: CGFloat = 0
    /// The top card has left the screen.
    @State private var away = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            VStack(spacing: 7) {
                ZStack {
                    card(face: top + 1)
                        .scaleEffect(away ? 1 : 0.92)
                        .opacity(away ? 1 : 0.55)
                    card(face: top)
                        .overlay(alignment: lean < 0 ? .topTrailing : .topLeading) { stamp }
                        .rotationEffect(.degrees(Double(lean) * (away ? 22 : 7)), anchor: .bottom)
                        .offset(x: lean * width * (away ? 1.2 : 0.14))
                        .opacity(away ? 0 : 1)
                }
                HStack(spacing: 6) {
                    button("xmark", lit: lean < 0)
                    button("heart.fill", lit: lean > 0)
                }
            }
        }
        .task {
            guard !motionReduced else { return }
            var count = 0
            while true {
                guard await pause(700) else { return }
                withAnimation(.easeOut(duration: 0.45)) { lean = count % 3 == 2 ? -1 : 1 }
                guard await pause(550) else { return }
                withAnimation(.easeIn(duration: 0.3)) { away = true }
                guard await pause(330) else { return }
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) {
                    top += 1
                    lean = 0
                    away = false
                }
                count += 1
            }
        }
    }

    private func card(face: Int) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(PreviewFace.gradient(face))
            .overlay(alignment: .bottomLeading) {
                // The name plate on glass, as on the real card.
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(.white.opacity(0.9)).frame(width: 34, height: 5)
                    Capsule().fill(.white.opacity(0.55)).frame(width: 52, height: 4)
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.18), in: .rect(cornerRadius: 8))
                .padding(6)
            }
    }

    private var stamp: some View {
        Image(systemName: lean < 0 ? "xmark" : "heart.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(lean < 0 ? Color.secondaryText : Color.hot, in: .circle)
            .padding(6)
            .scaleEffect(abs(lean) > 0 ? 1 : 0.4)
            .opacity(Double(abs(lean)))
    }

    private func button(_ symbol: String, lit: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(lit ? Color(uiColor: .systemBackground) : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 20)
            .background(lit ? Color.primary : Color(uiColor: .quaternarySystemFill), in: .capsule)
            .scaleEffect(lit ? 1.06 : 1)
    }
}

/// List: everyone in rows with Goodhour's suggestion already picked, then "Accept all" is pressed and every row is
/// ticked off at once.
private struct ListPreview: View {
    @Environment(\.motionReduced) private var motionReduced

    /// The suggestion per row: true is Like.
    private let likes = [true, false, true]

    @State private var pressed = false
    /// How many rows have been accepted, from the top.
    @State private var accepted = 0

    var body: some View {
        VStack(spacing: 7) {
            Capsule()
                .fill(Color.primary)
                .frame(height: 18)
                .overlay { Capsule().fill(Color(uiColor: .systemBackground).opacity(0.7)).frame(width: 46, height: 4) }
                .scaleEffect(pressed ? 0.92 : 1)
            ForEach(likes.indices, id: \.self) { row in
                self.row(row, like: likes[row], done: row < accepted)
            }
            Spacer(minLength: 0)
        }
        .task {
            guard !motionReduced else { return }
            // Out of step with the card beside it, so the two don't move together.
            guard await pause(400) else { return }
            while true {
                guard await pause(900) else { return }
                withAnimation(.easeOut(duration: 0.12)) { pressed = true }
                guard await pause(140) else { return }
                withAnimation(.spring(duration: 0.3)) { pressed = false }
                for row in likes.indices {
                    guard await pause(row == 0 ? 60 : 130) else { return }
                    withAnimation(.snappy(duration: 0.25)) { accepted = row + 1 }
                }
                guard await pause(1100) else { return }
                withAnimation(.easeInOut(duration: 0.35)) { accepted = 0 }
            }
        }
    }

    private func row(_ row: Int, like: Bool, done: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(PreviewFace.gradient(row)).frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 4) {
                TextBar(width: 30, opacity: 0.6)
                TextBar(width: 44)
            }
            Spacer(minLength: 0)
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.accent)
                    .transition(.scale.combined(with: .opacity))
            } else {
                HStack(spacing: 3) {
                    pill("xmark", picked: !like)
                    pill("heart.fill", picked: like)
                }
                .transition(.opacity)
            }
        }
        .frame(height: 24)
        .opacity(done ? 0.55 : 1)
    }

    private func pill(_ symbol: String, picked: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(picked ? Color(uiColor: .systemBackground) : Color.primary)
            .frame(width: 20, height: 14)
            .background(picked ? Color.primary : Color(uiColor: .quaternarySystemFill), in: .capsule)
    }
}

/// Waits, and says false once the preview is gone.
private func pause(_ milliseconds: Int) async -> Bool {
    (try? await Task.sleep(for: .milliseconds(milliseconds))) != nil
}
