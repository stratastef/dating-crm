import SwiftUI

/// The welcome, over everything for about 2.6 s right after a sign-in (never on a launch that restores the session):
/// the hour ring draws at the splash's size, the dot lands and sends out three accent ripples, then the greeting rises. A tap ends it
/// early. After a sign-in that created the account it plays the hour (`HourRing`) in step with the ring, since the
/// pattern traces the mark: six taps as the ring draws, a soft full one as the dot lands at 450 ms. A returning
/// sign-in keeps the done haptic that `DatingCRMApp` plays. With motion reduced the finished mark and greeting fade in
/// and out, and the haptic still plays.
///
/// With a `handoff` whose screen underneath has reported where its own mark sits (the welcome carousel's first page),
/// the welcome does not fade out: its mark glides into that spot and size while the white page and the greeting fade,
/// so the one mark carries over into the next screen.
struct Welcome: View {
    let newAccount: Bool
    var handoff: WelcomeHandoff? = nil
    /// Called when the welcome should go. `DatingCRMApp` fades it out.
    let finish: () -> Void

    @Environment(\.motionReduced) private var motionReduced
    @State private var ring = 0.0
    @State private var dot = 0.0
    @State private var landed = false
    @State private var words = false
    /// The mark's own frame, kept up to date but never read by `body`: the glide moves the mark, which moves this
    /// frame, so a `body` that read it would loop forever (the hang that froze the welcome on the phone).
    @State private var frame: CGRect = .zero
    /// The mark's frame when it started to leave, fixed for the glide.
    @State private var origin: CGRect?
    @State private var leaving = false

    /// The mark's width, ring edge to ring edge: the splash's (120 pt on the 512 grid), so the two match.
    private static let size: CGFloat = 120 * 392 / 512
    static let duration: Duration = .milliseconds(2600)

    var title: String { newAccount ? "Welcome to Goodhour" : "Welcome back" }
    var subtitle: String { newAccount ? "Fewer, better dates. Let's set it up your way." : "Picking up where you left off." }

    var body: some View {
        let still = motionReduced
        VStack(spacing: 24) {
            ZStack {
                if landed && !still {
                    ForEach(0..<3, id: \.self) { index in
                        Ripple(delay: Double(index) * 0.14)
                            .frame(width: HourMark.dotSize(side: Self.size), height: HourMark.dotSize(side: Self.size))
                            .offset(HourMark.dotOffset(side: Self.size))
                    }
                }
                HourMark(ring: still ? 1 : ring, dot: still ? 1 : dot)
                    .frame(width: Self.size, height: Self.size)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            }
            .frame(width: 120, height: 120)  // the splash's frame around the mark
            // Scaled about the mark's center, which is the frame's center, then moved onto the target.
            .scaleEffect(glide.scale)
            .offset(glide.offset)
            VStack(spacing: 8) {
                // The splash's wordmark size and tracking.
                Text(title)
                    .font(.system(size: 34, weight: .semibold, design: .serif))
                    .tracking(-0.68)
                Text(subtitle)
                    .font(.title3)
                    .foregroundStyle(.secondaryText)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            .opacity(leaving ? 0 : still || words ? 1 : 0)
            .offset(y: still || words ? 0 : 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color(uiColor: .systemBackground).opacity(leaving ? 0 : 1).ignoresSafeArea() }
        .contentShape(.rect)
        .allowsHitTesting(!leaving)
        .onTapGesture { Task { await leave() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(subtitle)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Continues")
        .task {
            if newAccount { HourRing.play() }
            AccessibilityNotification.Announcement("\(title). \(subtitle)").post()
            if !still {
                withAnimation(.easeInOut(duration: 0.4)) { ring = 1 }
                withAnimation(.easeOut(duration: 0.1).delay(0.35)) { dot = 1.25 }
                withAnimation(.easeOut(duration: 0.4).delay(0.6)) { words = true }
                try? await Task.sleep(for: .milliseconds(450))  // the dot lands with the hour's last tap
                landed = true
                withAnimation(.spring(duration: 0.3, bounce: 0.5)) { dot = 1 }
                try? await Task.sleep(for: Self.duration - .milliseconds(450))
            } else {
                try? await Task.sleep(for: Self.duration)
            }
            if !Task.isCancelled { await leave() }
        }
    }

    /// How far and how much the mark moves to sit on the handoff's target: nothing until it leaves.
    private var glide: (scale: CGFloat, offset: CGSize) {
        guard leaving, let target = handoff?.target, let origin, origin.width > 0 else { return (1, .zero) }
        return (target.width / origin.width, CGSize(width: target.midX - origin.midX, height: target.midY - origin.midY))
    }

    /// Ends the welcome. With a target and motion on, the mark glides onto it as the page and greeting fade, then the
    /// mark underneath shows in the same place and the welcome goes; otherwise it just goes.
    private func leave() async {
        guard !leaving else { return }
        guard let handoff, handoff.target != nil, frame.width > 0, !motionReduced else {
            handoff?.landed = true
            finish()
            return
        }
        origin = frame
        withAnimation(.spring(duration: Self.glideDuration, bounce: 0.15)) { leaving = true }
        try? await Task.sleep(for: .seconds(Self.glideDuration))
        handoff.landed = true
        finish()
    }

    static let glideDuration = 0.6
}

/// Where the screen under the welcome keeps its own copy of the mark, so the welcome's mark can glide into it.
/// That screen reports its mark's frame in `target` and hides its mark until `landed`.
@Observable final class WelcomeHandoff {
    var target: CGRect?
    var landed = false
}

extension EnvironmentValues {
    /// Set while a welcome is over the screen; nil otherwise, when a screen shows its mark as usual.
    @Entry var welcomeHandoff: WelcomeHandoff? = nil
}

/// One accent ring growing out of the dot and fading.
private struct Ripple: View {
    let delay: Double
    @State private var grown = false

    var body: some View {
        Circle()
            .stroke(.accent, lineWidth: 3)
            .scaleEffect(grown ? 9 : 1)
            .opacity(grown ? 0 : 0.6)
            .onAppear {
                withAnimation(.easeOut(duration: 1).delay(delay)) { grown = true }
            }
            .accessibilityHidden(true)
    }
}
