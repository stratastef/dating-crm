import Observation
import SwiftUI

/// The guided tour walks a first-time user through the five tabs. Each tab's step waits for the user to tap that tab
/// (the tab bar is the one part the scrim leaves clear), then spotlights the part of the screen it explains. It shows
/// once on this phone after sign-in (after setup for a new account); Skip ends it at any step, and You > Help >
/// Replay the tour shows it again. `MainTabView` hosts it as `GuidedTourOverlay`.
extension EnvironmentValues {
    /// True while something covers the app at launch or sign-in (the splash), so the guided tour waits for it to
    /// close instead of starting underneath. `DatingCRMApp` sets it.
    @Entry var tourHeld = false
    /// Where each tab's spotlight target is on screen. `MainTabView` provides it; `.tourSpotlight` reports to it.
    @Entry var tourSpotlights: TourSpotlights? = nil
}

enum GuidedTour {
    struct Step: Equatable {
        let tab: MainTabView.AppTab
        let symbol: String
        let title: String
        let body: String
        /// The step spotlights its tab's `.tourSpotlight` target. False for the welcome.
        var spotlit: Bool = true
    }

    /// The tour has been seen or skipped on this phone. False shows it; You > Replay the tour sets it false.
    static let seenKey = "guidedTourSeen"

    /// Scripted simulator checks (`DCRM_TOKEN`, see `Session.init`) start with the tour seen, so it never covers
    /// their screenshots. `DCRM_TOUR` (any value) shows it anyway.
    static var seenByDefault: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["DCRM_TOKEN"] != nil && environment["DCRM_TOUR"] == nil
    }

    static let steps: [Step] = [
        Step(
            tab: .today, symbol: "hand.wave",
            title: "Welcome to Goodhour",
            body: "A quick look at the five tabs. Tap each one as it comes up. Skip it any time, and replay it from You.",
            spotlit: false),
        Step(
            tab: .today, symbol: "calendar",
            title: "Today",
            body: "This number is what waits on you. Tap it to open Review. Below it are today's dates, overdue next actions and quiet chats."),
        Step(
            tab: .review, symbol: "checklist",
            title: "Review",
            body: "Drafts written in your voice wait here, one per match. Edit one, then Send or Copy it. Nothing reaches a match until you do."),
        Step(
            tab: .pipeline, symbol: "person.2",
            title: "Pipeline",
            body: "Every match, grouped by who acts next: you, autopilot or them. Waiting for you comes first. Tap a card to see the chat."),
        Step(
            tab: .swipe, symbol: "rectangle.stack",
            title: "Swipe",
            body: "With Copilot, Goodhour suggests Like or Pass for each profile and says why. You make the call. Turn it on under Autopilot."),
        Step(
            tab: .you, symbol: "person.crop.circle",
            title: "You",
            body: "Autopilot sets how much Goodhour does alone, job by job, and Pause stops it all. Your dashboard lives here too."),
    ]

    /// The step after `index`, or nil when `index` is the last one and the tour is over.
    static func next(after index: Int) -> Int? {
        index + 1 < steps.count ? index + 1 : nil
    }

    /// The step waits for its tab to be tapped: it is on another tab than the one showing.
    static func waitsForTap(step index: Int, showing tab: MainTabView.AppTab) -> Bool {
        steps[index].tab != tab
    }
}

/// The frames of the tour's spotlight targets, in global coordinates, one per tab.
@Observable final class TourSpotlights {
    var frames: [MainTabView.AppTab: CGRect] = [:]
}

extension View {
    /// Marks this view as what the guided tour spotlights on `tab`. `active: false` leaves it unmarked, for a row
    /// that is only sometimes the first.
    func tourSpotlight(_ tab: MainTabView.AppTab, active: Bool = true) -> some View {
        modifier(TourSpotlightReporter(tab: tab, active: active))
    }
}

private struct TourSpotlightReporter: ViewModifier {
    let tab: MainTabView.AppTab
    let active: Bool
    @Environment(\.tourSpotlights) private var spotlights

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                guard active, let spotlights, spotlights.frames[tab] != frame else { return }
                spotlights.frames[tab] = frame
            }
            .onDisappear {
                if active { spotlights?.frames[tab] = nil }
            }
    }
}

/// The tour over the tabs: a scrim with a hole, and the step's card. While a step waits for its tab, the hole is the
/// tab bar, the only place a tap reaches. Once the tab is open, the hole is the step's spotlight target, the scrim
/// takes every tap, and the card moves to the top when the target is low on the screen.
struct GuidedTourOverlay: View {
    @Binding var index: Int
    @Binding var selection: MainTabView.AppTab
    @Binding var haptic: Haptic?
    let spotlights: TourSpotlights
    let finish: () -> Void

    @Environment(\.motionReduced) private var motionReduced
    @State private var pulse = false

    private var step: GuidedTour.Step { GuidedTour.steps[index] }
    private var waiting: Bool { GuidedTour.waitsForTap(step: index, showing: selection) }

    var body: some View {
        GeometryReader { proxy in
            // Full screen, safe areas included: the scrim and the frames share one coordinate space.
            let size = proxy.size
            let origin = proxy.frame(in: .global).origin
            let insets = Self.windowInsets
            // The floating tab bar and what lies below it.
            let tabBar = CGRect(
                x: 8, y: size.height - insets.bottom - 70, width: size.width - 16, height: insets.bottom + 70)
            let hole: CGRect? = waiting ? tabBar : target(in: size, origin: origin)
            // The card takes whichever side of the spotlight has more room, so it covers as little of it as it can.
            let cardOnTop = !waiting && (hole.map { $0.minY - insets.top > tabBar.minY - $0.maxY } ?? false)

            ZStack(alignment: cardOnTop ? .top : .bottom) {
                scrim(hole: hole, size: size)
                if let hole {
                    RoundedRectangle(cornerRadius: waiting ? 32 : 18)
                        .stroke(.white.opacity(0.9), lineWidth: 2)
                        .frame(width: hole.width, height: hole.height)
                        .scaleEffect(pulse && !motionReduced ? 1.02 : 1)
                        .position(x: hole.midX, y: hole.midY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                GuidedTourCard(index: $index, haptic: $haptic, waiting: waiting, back: back, finish: finish)
                    .padding(.horizontal, 16)
                    .padding(cardOnTop ? .top : .bottom, cardOnTop ? insets.top + 8 : insets.bottom + 76)
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
        .onChange(of: selection) { _, tab in
            // The tap the step waited for.
            if tab == step.tab { haptic = Haptic(.tap) }
        }
        .onAppear {
            guard !motionReduced else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .animation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.35), value: waiting)
        .animation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.35), value: index)
    }

    /// The spotlight target in this view's coordinates, padded, or nil when it is not on screen.
    private func target(in size: CGSize, origin: CGPoint) -> CGRect? {
        guard step.spotlit, let frame = spotlights.frames[step.tab] else { return nil }
        let local = frame.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -8, dy: -8)
        let visible = local.intersection(CGRect(origin: .zero, size: size))
        return visible.isNull || visible.height < 24 ? nil : visible
    }

    /// Dims all but `hole`. Taps reach the app only through the hole, and only while the step waits for its tab.
    private func scrim(hole: CGRect?, size: CGSize) -> some View {
        var path = Path(CGRect(origin: .zero, size: size).insetBy(dx: -200, dy: -200))
        if let hole { path.addRoundedRect(in: hole, cornerSize: CGSize(width: 18, height: 18)) }
        var catcher = Path(CGRect(origin: .zero, size: size).insetBy(dx: -200, dy: -200))
        if waiting, let hole { catcher.addRect(hole) }
        return path
            .fill(.black.opacity(0.45), style: FillStyle(eoFill: true))
            .contentShape(catcher, eoFill: true)
            .accessibilityHidden(true)
    }

    /// The window's safe area: the overlay ignores it, so its own proxy reads zero.
    private static var windowInsets: UIEdgeInsets {
        let scene = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene
        return scene?.keyWindow?.safeAreaInsets ?? .zero
    }

    private func back() {
        let previous = index - 1
        guard previous >= 0 else { return }
        haptic = Haptic(.tap)
        index = previous
        selection = GuidedTour.steps[previous].tab
    }
}

/// The tour's card for one step: the tab's symbol, its name, one or two sentences, step dots, and Skip, Back and
/// Next (Done on the last step). While the step waits for its tab, the card asks for that tap instead of Next.
struct GuidedTourCard: View {
    @Binding var index: Int
    /// Played by the host, which stays on screen when the card goes.
    @Binding var haptic: Haptic?
    let waiting: Bool
    let back: () -> Void
    let finish: () -> Void

    @Environment(\.motionReduced) private var motionReduced

    private var step: GuidedTour.Step { GuidedTour.steps[index] }
    private var isLast: Bool { GuidedTour.next(after: index) == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: step.symbol)
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .background(.accentSoft, in: .circle)
                    .accessibilityHidden(true)
                Spacer()
                Button("Skip") {
                    haptic = Haptic(.tap)
                    finish()
                }
                .font(.body.weight(.semibold))
                .frame(minHeight: 44)
                .opacity(isLast && !waiting ? 0 : 1)
                .disabled(isLast && !waiting)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(step.title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(waiting ? "Tap \(step.title) in the tab bar below." : step.body)
                    .fontDesign(.serif)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .id("\(index)-\(waiting)")
            .transition(motionReduced ? AnyTransition.opacity : AnyTransition.asymmetric(
                insertion: AnyTransition.move(edge: .trailing).combined(with: .opacity),
                removal: AnyTransition.move(edge: .leading).combined(with: .opacity)))
            HStack(spacing: 12) {
                dots
                Spacer()
                if index > 0 {
                    Button("Back", action: back)
                        .buttonStyle(.secondaryCapsule)
                        .fixedSize()
                }
                if !waiting {
                    Button(isLast ? "Done" : "Next") { advance() }
                        .buttonStyle(.primaryCapsule)
                        .fixedSize()
                }
            }
        }
        .padding(20)
        .clipped()
        .background {
            // Clear glass, on a layer of its own behind the content: glass on the content would turn the black Next
            // capsule grey.
            Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 28))
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(GuidedTour.steps.indices, id: \.self) { i in
                Capsule()
                    .fill(i == index ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                    .frame(width: i == index ? 16 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(index + 1) of \(GuidedTour.steps.count)")
    }

    private func advance() {
        if let next = GuidedTour.next(after: index) {
            haptic = Haptic(.tap)
            index = next
        } else {
            haptic = Haptic(.done)
            finish()
        }
    }
}
