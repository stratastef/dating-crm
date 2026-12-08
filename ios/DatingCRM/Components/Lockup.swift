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

/// The static hour mark: a ring with one dot at one o'clock, on the brand kit's 512 grid (ring radius 168,
/// stroke 56, dot radius 40, the ring stopping 26.87° either side of the dot). Fills its frame.
struct HourMark: View {
    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / 392  // the ring's outer diameter: 2 × (168 + 28)
            let gap = 26.87
            ZStack {
                Circle()
                    .trim(from: 0, to: (360 - 2 * gap) / 360)
                    .stroke(.primary, style: StrokeStyle(lineWidth: 56 * unit, lineCap: .round))
                    .rotationEffect(.degrees(30 + gap - 90))  // a circle's trim starts at three o'clock
                    .frame(width: 336 * unit, height: 336 * unit)
                Circle()
                    .fill(.accent)
                    .frame(width: 80 * unit, height: 80 * unit)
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
