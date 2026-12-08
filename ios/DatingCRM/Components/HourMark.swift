import SwiftUI

/// The hour mark, on the brand kit's 512 grid: a ring (radius 168, stroke 56) open at one o'clock, and the accent dot
/// (radius 40) at one o'clock. `ring` is how much of the ring is drawn, 0 to 1, clockwise from just past the dot;
/// `dot` is the dot's scale. The splash and the welcome animate both.
struct HourMark: View {
    var ring: Double = 1
    var dot: Double = 1
    var size: CGFloat = 120

    /// The ring stops this far either side of the dot: the dot, the ring's round caps and a 3.5° gap.
    static let gap = 26.87

    var body: some View {
        let unit = size / 512
        ZStack {
            Circle()
                .trim(from: 0, to: (360 - 2 * Self.gap) / 360 * ring)
                .stroke(.primary, style: StrokeStyle(lineWidth: 56 * unit, lineCap: .round))
                .rotationEffect(.degrees(30 + Self.gap - 90))  // a circle's trim starts at three o'clock
                .frame(width: 336 * unit, height: 336 * unit)
            Circle()
                .fill(.accent)
                .frame(width: 80 * unit, height: 80 * unit)
                .scaleEffect(dot)
                .offset(Self.dotOffset(size: size))
        }
        .frame(width: size, height: size)
    }

    /// Where the dot sits, from the mark's center: one o'clock on the ring.
    static func dotOffset(size: CGFloat) -> CGSize {
        let radius = 168 * size / 512
        return CGSize(width: radius * sin(.pi / 6), height: -radius * cos(.pi / 6))
    }
}
