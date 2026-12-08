import SwiftUI

/// The Goodhour lockup (docs/brand): the hour mark on the left, then the `goodhour` wordmark in Newsreader SemiBold,
/// tracking −2%. The mark spans the wordmark from ascender to descender, with a gap of 0.3 × its diameter. Both scale
/// with Dynamic Type from the large title's size.
struct Lockup: View {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34

    var body: some View {
        HStack(spacing: 0.3 * size * 1.1) {
            HourMark()
                .frame(width: size * 1.1, height: size * 1.1)
            Text("goodhour")
                .font(.wordmark(size: size))
                .tracking(-0.02 * size)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Goodhour")
        .accessibilityAddTraits(.isHeader)
    }
}

/// The hour mark: a ring with one dot at one o'clock, on the brand kit's 512 grid (ring radius 168,
/// stroke 56, dot radius 40, the ring stopping 26.87° either side of the dot). Fills its frame. `ring` is how much of
/// the ring is drawn, 0 to 1, clockwise from just past the dot, and `dot` the dot's scale: the splash and the welcome
/// animate both.
struct HourMark: View {
    var ring: Double = 1
    var dot: Double = 1

    /// Where the dot's center sits from the center of a mark `side` points across: one o'clock on the ring.
    static func dotOffset(side: CGFloat) -> CGSize {
        let radius = 168 * side / 392
        return CGSize(width: radius * sin(.pi / 6), height: -radius * cos(.pi / 6))
    }

    /// The dot's diameter in a mark `side` points across.
    static func dotSize(side: CGFloat) -> CGFloat { 80 * side / 392 }

    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / 392  // the ring's outer diameter: 2 × (168 + 28)
            let gap = 26.87
            ZStack {
                Circle()
                    .trim(from: 0, to: (360 - 2 * gap) / 360 * ring)
                    .stroke(.primary, style: StrokeStyle(lineWidth: 56 * unit, lineCap: .round))
                    .rotationEffect(.degrees(30 + gap - 90))  // a circle's trim starts at three o'clock
                    .frame(width: 336 * unit, height: 336 * unit)
                Circle()
                    .fill(.accent)
                    .frame(width: 80 * unit, height: 80 * unit)
                    .scaleEffect(dot)
                    .offset(x: 168 * unit * sin(.pi / 6), y: -168 * unit * cos(.pi / 6))  // one o'clock
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }
}

extension Font {
    /// Newsreader SemiBold at its 36 pt optical size, bundled in `Fonts/` (SIL Open Font License). Only for the
    /// wordmark: the app's own text stays SF Pro and New York (ADR 0009).
    static func wordmark(size: CGFloat) -> Font { .custom("Newsreader36pt-SemiBold", fixedSize: size) }
}
