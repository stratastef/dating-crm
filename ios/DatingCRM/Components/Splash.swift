import SwiftUI

/// The animated splash (docs/brand/motion-and-haptics.md), over the app on a cold launch only: `DatingCRMApp` keeps it
/// in state that lives as long as the process, so a resume never shows it. The generated launch screen before it is
/// blank paper, so nothing jumps. The hour ring draws clockwise from just past one o'clock, the dot lands at one
/// o'clock, the wordmark rises. With motion reduced, the finished mark shows for 600 ms, then fades.
/// The hour haptic traces the mark as it draws, landing with the dot (Stefan's call, 2026-12-08); with motion reduced,
/// one soft tap as the finished mark shows.
struct Splash: View {
    /// Today's first load is over, or there is no Today to wait for.
    let ready: Bool
    /// Called once the splash has faded out. `DatingCRMApp` removes it.
    let finish: () -> Void

    @Environment(\.motionReduced) private var motionReduced
    @Environment(\.scenePhase) private var scenePhase
    /// When the app came to the foreground, so the splash is on screen. On a cold launch iOS can still be showing the
    /// launch screen when the view first appears: starting then played part of the animation, or all of it, unseen.
    @State private var shown: ContinuousClock.Instant?
    @State private var ring = 0.0
    @State private var dot = 0.0
    @State private var word = false
    /// The splash fades itself out: an animation around the app's `splash = false` was lost at the scene root, so the
    /// splash vanished in one frame (measured frame by frame in the simulator).
    @State private var leaving = false

    /// The mark's 512 grid, in points.
    private static let size: CGFloat = 120
    /// The ring stops this far either side of the dot: the dot, the ring's round caps and a 3.5° gap.
    private static let gap = 26.87

    var body: some View {
        VStack(spacing: 24) {
            mark
            // shortcut: New York stands in for the wordmark's Newsreader SemiBold, which the app does not bundle.
            Text("goodhour")
                .font(.system(size: 34, weight: .semibold, design: .serif))
                .tracking(-0.68)  // -2%
                .opacity(motionReduced || word ? 1 : 0)
                .offset(y: motionReduced || word ? 0 : 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color(uiColor: .systemBackground).ignoresSafeArea() }  // paper, as on the launch screen
        .opacity(leaving ? 0 : 1)
        .accessibilityHidden(true)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active, shown == nil { shown = .now }
        }
        .task(id: shown) {
            guard shown != nil else { return }
            guard !motionReduced else {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()  // just the landing
                return
            }
            withAnimation(.easeInOut(duration: 0.52).delay(0.12)) { ring = 1 }
            withAnimation(.easeOut(duration: 0.18).delay(0.56)) { dot = 1.18 }
            withAnimation(.easeOut(duration: 0.32).delay(0.76)) { word = true }
            // The hour's six rising taps run under the ring; its full tap, 450 ms in, lands with the dot at 740 ms.
            try? await Task.sleep(for: .milliseconds(290))
            HourRing.play()
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.spring(duration: 0.18, bounce: 0.45)) { dot = 1 }  // damping 0.55, settled by 920 ms
        }
        .task(id: Gate(ready: ready, shown: shown)) {
            guard let shown else { return }
            try? await Task.sleep(for: Self.wait(ready: ready, reduced: motionReduced, elapsed: .now - shown))
            guard !Task.isCancelled else { return }
            // 450 ms reads as a handover rather than a cut; with motion reduced, ADR 0009's 300 ms fade. The app removes
            // the splash only once it is invisible.
            withAnimation(.easeInOut(duration: motionReduced ? 0.3 : 0.45)) { leaving = true } completion: { finish() }
        }
    }

    /// The hour ring with its dot at one o'clock, on the brand kit's 512 grid: ring radius 168, stroke 56, dot radius 40.
    private var mark: some View {
        let unit = Self.size / 512
        return ZStack {
            Circle()
                .trim(from: 0, to: (360 - 2 * Self.gap) / 360 * (motionReduced ? 1 : ring))
                .stroke(.primary, style: StrokeStyle(lineWidth: 56 * unit, lineCap: .round))
                .rotationEffect(.degrees(30 + Self.gap - 90))  // a circle's trim starts at three o'clock
                .frame(width: 336 * unit, height: 336 * unit)
            Circle()
                .fill(.accent)
                .frame(width: 80 * unit, height: 80 * unit)
                .scaleEffect(motionReduced ? 1 : dot)
                .offset(x: 168 * unit * sin(.pi / 6), y: -168 * unit * cos(.pi / 6))  // one o'clock
        }
        .frame(width: Self.size, height: Self.size)
    }

    private struct Gate: Equatable {
        let ready: Bool
        let shown: ContinuousClock.Instant?
    }

    /// How much longer the splash stays, `elapsed` after it showed: until the whole animation has played and the
    /// finished wordmark has held for 600 ms (1.68 s), and Today is ready, and never past that. Leaving any earlier cut
    /// the wordmark off before it read as finished.
    /// With motion reduced (Reduce Motion or Low Power Mode) the finished mark still holds for 600 ms: leaving at once
    /// read as a flicker. A slower load shows Today's own loading state instead, so the splash never makes anyone wait
    /// long.
    static func wait(ready: Bool, reduced: Bool, elapsed: Duration) -> Duration {
        // With motion reduced the mark has been seen; otherwise the wordmark rose by 1080 ms and has held 600 ms.
        let played: Duration = .milliseconds(reduced ? 600 : 1680)
        let end: Duration = .milliseconds(1680)
        return max(min(ready ? max(elapsed, played) : end, end) - elapsed, .zero)
    }
}

extension EnvironmentValues {
    /// Today calls it once its first load is over, so the splash can hand over. `DatingCRMApp` sets it.
    @Entry var todayLoaded: @MainActor () -> Void = {}
}
