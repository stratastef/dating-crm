import SwiftUI

// Skeleton loading: soft grey shapes where content will land, so a screen keeps its shape while it loads instead of
// jumping when the data comes in. A light band sweeps across every shape on the screen at once, left to right; with
// motion reduced the shapes hold still. Show a skeleton on a first load only: a reload keeps what is on screen.

extension ShapeStyle where Self == Color {
    /// The skeleton's grey: a system fill, so it reads on any background, light or dark.
    static var skeleton: Color { Color(uiColor: .secondarySystemFill) }
}

/// The sweeping band. Every shimmering view reads the same clock and places the band in screen coordinates, so the
/// shapes of a screen light up as one sweep, not each on its own.
struct Shimmer: ViewModifier {
    @Environment(\.motionReduced) private var motionReduced

    /// One sweep, then a short rest.
    static let period: Double = 1.6
    /// How far the band travels: past the widest phone, so it starts and ends off screen.
    private static let travel: CGFloat = 520
    private static let band: CGFloat = 180

    // Brighter than the grey in light mode, a faint lift in dark mode.
    private static let highlight = Color(
        uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.09) : UIColor(white: 1, alpha: 0.6) })

    func body(content: Content) -> some View {
        content
            .overlay {
                if !motionReduced {
                    TimelineView(.animation) { timeline in
                        GeometryReader { geometry in
                            LinearGradient(
                                colors: [.clear, Self.highlight, .clear], startPoint: .leading, endPoint: .trailing
                            )
                            .frame(width: Self.band)
                            .offset(x: Self.bandX(at: timeline.date) - geometry.frame(in: .global).minX)
                        }
                    }
                    .mask { content }
                    .allowsHitTesting(false)
                }
            }
    }

    /// The band's leading edge in screen coordinates: off the left edge, across, off the right edge, then a rest.
    static func bandX(at date: Date) -> CGFloat {
        let progress = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
        let sweep = min(progress / 0.75, 1)  // the last quarter of the period rests off screen
        return -band + CGFloat(sweep) * (travel + band)
    }
}

extension View {
    /// Shimmers and stands in for content that is loading: VoiceOver reads "Loading" once, and taps pass through.
    func skeleton() -> some View {
        modifier(Shimmer())
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading")
    }
}

/// A line of text that has not loaded: `width` points wide, or as wide as it may be when nil.
struct SkeletonBar: View {
    var width: CGFloat?
    var height: CGFloat = 14

    var body: some View {
        RoundedRectangle(cornerRadius: min(height / 2, 8))
            .fill(.skeleton)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// What a list row looks like before it loads, in the shape of the row it stands in for.
struct SkeletonRow: View {
    enum Kind {
        /// `CardRow`: the face, then the name and "Chatting · Tinder".
        case card
        /// A label with a switch.
        case toggle
        /// A heading over a line or two of text.
        case text
        /// A label with a chevron, as in You.
        case link
    }

    var kind: Kind = .text
    /// Varies the widths from row to row, so a column of rows does not look stamped out.
    var index = 0

    private var width: CGFloat { [150, 110, 180, 130][index % 4] }

    var body: some View {
        Group {
            switch kind {
            case .card:
                HStack(spacing: 14) {
                    Circle().fill(.skeleton).frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBar(width: width * 0.8, height: 16)
                        SkeletonBar(width: width, height: 12)
                    }
                    Spacer(minLength: 0)
                }
            case .toggle:
                HStack {
                    SkeletonBar(width: width, height: 16)
                    Spacer(minLength: 0)
                    Capsule().fill(.skeleton).frame(width: 51, height: 31)
                }
            case .text:
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonBar(width: width, height: 16)
                    SkeletonBar(height: 12)
                    SkeletonBar(width: width * 1.4, height: 12)
                }
                .padding(.vertical, 4)
            case .link:
                SkeletonBar(width: width * 0.8, height: 16)
            }
        }
        .frame(minHeight: 44)
        .skeleton()
        // One "Loading" for a column of rows.
        .accessibilityHidden(index > 0)
    }
}

/// A column of skeleton rows for a List's first load.
struct SkeletonRows: View {
    var kind: SkeletonRow.Kind = .text
    var count = 5

    var body: some View {
        ForEach(0..<count, id: \.self) { SkeletonRow(kind: kind, index: $0) }
    }
}

/// The chat before its messages load: bubbles on both sides, the match's on the left and the user's on the right.
struct SkeletonBubbles: View {
    private static let bubbles: [(mine: Bool, width: CGFloat, height: CGFloat)] = [
        (false, 210, 38), (false, 150, 38), (true, 230, 58), (false, 180, 38), (true, 120, 38), (true, 200, 38),
    ]

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Self.bubbles.indices, id: \.self) { index in
                let bubble = Self.bubbles[index]
                RoundedRectangle(cornerRadius: 20)
                    .fill(.skeleton)
                    .frame(width: bubble.width, height: bubble.height)
                    .frame(maxWidth: .infinity, alignment: bubble.mine ? .trailing : .leading)
            }
        }
        .skeleton()
    }
}

/// The Dashboard headline before it loads, the same height as `DashboardHeadline`, so the row does not jump.
struct SkeletonHeadline: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SkeletonBar(width: 90, height: 34)
            SkeletonBar(width: 220, height: 17)
            SkeletonBar(width: 180, height: 14)
            SkeletonBar(width: 120, height: 14)
        }
        .padding(.vertical, 8)
        .skeleton()
    }
}

/// A Review item before the queue loads: the face area, then the plate.
struct SkeletonPhotoCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 200)
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBar(width: 140, height: 20)
                SkeletonBar(width: 200, height: 14)
                SkeletonBar(height: 14)
                SkeletonBar(width: 230, height: 14)
                Capsule().fill(.skeleton).frame(height: 44).padding(.top, 6)
            }
            .padding(14)
            .background(Color(uiColor: .systemBackground).opacity(0.72), in: .rect(cornerRadius: 24))
            .padding(10)
        }
        .background(.skeleton, in: .rect(cornerRadius: 30))
        .skeleton()
    }
}
