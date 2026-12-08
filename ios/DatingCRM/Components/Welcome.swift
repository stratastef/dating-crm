import SwiftUI

/// The welcome, over everything for about 2.6 s right after a sign-in (never on a launch that restores the session):
/// the hour ring draws at the splash's size, the dot lands and sends out three accent ripples, then the greeting rises. A tap ends it
/// early. After a sign-in that created the account it plays the hour (`HourRing`) in step with the ring, since the
/// pattern traces the mark: six taps as the ring draws, a soft full one as the dot lands at 450 ms. A returning
/// sign-in keeps the done haptic that `DatingCRMApp` plays. With motion reduced the finished mark and greeting fade in
/// and out, and the haptic still plays.
struct Welcome: View {
    let newAccount: Bool
    /// Called when the welcome should go. `DatingCRMApp` fades it out.
    let finish: () -> Void

    @Environment(\.motionReduced) private var motionReduced
    @State private var ring = 0.0
    @State private var dot = 0.0
    @State private var landed = false
    @State private var words = false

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
            }
            .frame(width: 120, height: 120)  // the splash's frame around the mark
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
            .opacity(still || words ? 1 : 0)
            .offset(y: still || words ? 0 : 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color(uiColor: .systemBackground).ignoresSafeArea() }
        .contentShape(.rect)
        .onTapGesture(perform: finish)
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
            if !Task.isCancelled { finish() }
        }
    }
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
