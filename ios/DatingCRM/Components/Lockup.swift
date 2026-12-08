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
/// animate both. With `draw` set, Core Animation draws the ring instead and `ring` is unused: the splash's ring then
/// draws in the render server, so work on the main thread (Today loading underneath) cannot stall it.
struct HourMark: View {
    var ring: Double = 1
    var dot: Double = 1
    var draw: RingDraw?

    /// The ring drawn by Core Animation: hidden until `drawn`, then drawn clockwise with ease-in-out over `duration`
    /// seconds after `delay`, or at once with a zero `duration`.
    struct RingDraw: Equatable {
        var drawn: Bool
        var duration = 0.52
        var delay = 0.12
    }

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
                if let draw {
                    RingStroke(draw: draw, sweep: (360 - 2 * gap) / 360, start: .degrees(30 + gap - 90))
                        .frame(width: 336 * unit, height: 336 * unit)
                } else {
                    Circle()
                        .trim(from: 0, to: (360 - 2 * gap) / 360 * ring)
                        .stroke(.primary, style: StrokeStyle(lineWidth: 56 * unit, lineCap: .round))
                        .rotationEffect(.degrees(30 + gap - 90))  // a circle's trim starts at three o'clock
                        .frame(width: 336 * unit, height: 336 * unit)
                }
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

/// The hour mark's ring as a `CAShapeLayer`, its stroke centered on the frame's edge: 56 wide on a 336 circle. SwiftUI
/// animates a `trim` on the main thread, frame by frame, so any main-thread work stuttered it; a `strokeEnd`
/// animation runs in the render server.
private struct RingStroke: UIViewRepresentable {
    let draw: HourMark.RingDraw
    /// How much of the circle the ring covers, 0 to 1, clockwise from `start`.
    let sweep: Double
    /// Where the ring starts, clockwise from three o'clock.
    let start: Angle

    func makeUIView(context: Context) -> RingView { RingView() }

    func updateUIView(_ view: RingView, context: Context) {
        view.arc = (start.radians, sweep)
        view.show(draw)
    }

    final class RingView: UIView {
        override class var layerClass: AnyClass { CAShapeLayer.self }

        private var shape: CAShapeLayer { layer as! CAShapeLayer }
        var arc = (start: 0.0, sweep: 1.0) {
            didSet { if arc != oldValue { setNeedsLayout() } }
        }
        private var drawn = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isUserInteractionEnabled = false
            shape.fillColor = nil
            shape.lineCap = .round
            shape.strokeEnd = 0
            // The stroke color is resolved for light or dark, so it follows a change.
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RingView, _) in view.setNeedsLayout() }
        }

        required init?(coder: NSCoder) {
            fatalError("not used from a storyboard")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let side = min(bounds.width, bounds.height)
            shape.lineWidth = side / 6  // 56 of 336
            shape.strokeColor = UIColor.label.resolvedColor(with: traitCollection).cgColor  // SwiftUI's .primary
            shape.path = UIBezierPath(
                arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: side / 2,
                startAngle: arc.start, endAngle: arc.start + 2 * .pi * arc.sweep, clockwise: true
            ).cgPath
        }

        func show(_ draw: HourMark.RingDraw) {
            guard draw.drawn != drawn else { return }
            drawn = draw.drawn
            shape.strokeEnd = drawn ? 1 : 0  // a view's own layer does not animate this implicitly
            guard drawn, draw.duration > 0 else { return }
            let animation = CABasicAnimation(keyPath: "strokeEnd")
            animation.fromValue = 0
            animation.toValue = 1
            animation.duration = draw.duration
            animation.beginTime = shape.convertTime(CACurrentMediaTime(), from: nil) + draw.delay
            animation.fillMode = .backwards  // hidden through the delay
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)  // SwiftUI's easeInOut
            shape.add(animation, forKey: "draw")
        }
    }
}

extension Font {
    /// Newsreader SemiBold at its 36 pt optical size, bundled in `Fonts/` (SIL Open Font License). Only for the
    /// wordmark: the app's own text stays SF Pro and New York (ADR 0009).
    static func wordmark(size: CGFloat) -> Font { .custom("Newsreader36pt-SemiBold", fixedSize: size) }
}
