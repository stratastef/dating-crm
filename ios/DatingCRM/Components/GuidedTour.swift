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
        /// What the bubble says while the step waits for its tab to be tapped.
        var prompt: String = ""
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
            body: "This is what waits on you. Tap Review them any time to open Review."),
        Step(
            tab: .review, symbol: "checklist",
            title: "Review",
            body: "Drafts written in your voice wait here. Edit one, then Send or Copy it. Nothing reaches a match until you do.",
            prompt: "Tap Review below to see the drafts waiting for you."),
        Step(
            tab: .pipeline, symbol: "person.2",
            title: "Pipeline",
            body: "Every match, grouped by who acts next: you, autopilot or them. Waiting for you comes first.",
            prompt: "Tap Pipeline below to see every match."),
        Step(
            tab: .swipe, symbol: "rectangle.stack",
            title: "Swipe",
            body: "With Copilot, Goodhour suggests Like or Pass for each profile and says why. You make the call.",
            prompt: "Tap Swipe below to see profile suggestions."),
        Step(
            tab: .you, symbol: "person.crop.circle",
            title: "You",
            body: "Autopilot sets how much Goodhour does alone, job by job. Change it any time.",
            prompt: "Tap You below for Autopilot and your settings."),
    ]

    /// The step after `index`, or nil when `index` is the last one and the tour is over.
    static func next(after index: Int) -> Int? {
        index + 1 < steps.count ? index + 1 : nil
    }

    /// Where a tab sits in iOS 26's floating tab bar on a screen of `size`: five equal items 29 pt in from the sides
    /// and 21 pt up from the bottom, 62 pt high, as measured in the simulator on an iPhone 17 Pro Max. An estimate
    /// for the glow and the tap area; the tap itself reaches the real tab bar.
    static func tabItemFrame(_ tab: MainTabView.AppTab, in size: CGSize) -> CGRect {
        let tabs: [MainTabView.AppTab] = [.today, .review, .pipeline, .swipe, .you]
        let bar = CGRect(x: 29, y: size.height - 21 - 62, width: size.width - 58, height: 62)
        let width = bar.width / CGFloat(tabs.count)
        let index = CGFloat(tabs.firstIndex(of: tab) ?? 0)
        return CGRect(x: bar.minX + index * width, y: bar.minY, width: width, height: bar.height).insetBy(dx: 2, dy: 2)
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
    /// The last frame seen. A view that comes back unchanged gets no new geometry change, so it reports this again.
    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { new in
                frame = new
                publish()
            }
            .onAppear(perform: publish)
            .onChange(of: active) { publish() }
            .onDisappear {
                if active, spotlights?.frames[tab] == frame { spotlights?.frames[tab] = nil }
            }
    }

    private func publish() {
        guard active, let frame, let spotlights, spotlights.frames[tab] != frame else { return }
        spotlights.frames[tab] = frame
    }
}

/// The tour over the tabs: a scrim with a hole, and a glass bubble beside the hole that points at it. While a step
/// waits for its tab, the hole is that tab (the only place a tap reaches) with a glow around it.
/// Once the tab is open, the hole is the step's spotlight target and the scrim takes every tap. The welcome has no
/// hole: its bubble sits at the bottom.
struct GuidedTourOverlay: View {
    @Binding var index: Int
    @Binding var selection: MainTabView.AppTab
    @Binding var haptic: Haptic?
    let spotlights: TourSpotlights
    let finish: () -> Void

    @Environment(\.motionReduced) private var motionReduced
    @State private var pulse = false
    /// The bubble's height as last laid out, to place it beside its target.
    @State private var cardHeight: CGFloat = 170

    private var step: GuidedTour.Step { GuidedTour.steps[index] }
    private var waiting: Bool { GuidedTour.waitsForTap(step: index, showing: selection) }

    var body: some View {
        GeometryReader { proxy in
            // Full screen, safe areas included: the scrim and the frames share one coordinate space.
            let size = proxy.size
            let insets = Self.windowInsets
            let tabItem = GuidedTour.tabItemFrame(step.tab, in: size)
            // Only the tab to tap takes taps: its whole slot, down to the bottom of the screen.
            let tapArea = CGRect(x: tabItem.minX - 2, y: tabItem.minY - 8, width: tabItem.width + 4, height: size.height - tabItem.minY + 8)
            let spot = target(in: size, origin: proxy.frame(in: .global).origin)
            // What the bubble points at: the tab to tap, or the spotlight.
            let anchor: CGRect? = waiting ? tabItem : spot
            let width = min(size.width - 32, 340)

            ZStack(alignment: .topLeading) {
                scrim(cutout: waiting ? tabItem : spot, catchless: waiting ? tapArea : nil, size: size)
                if waiting {
                    Capsule()
                        .stroke(Color.accent, lineWidth: 2)
                        .shadow(color: Color.accent.opacity(0.8), radius: pulse ? 14 : 6)
                        .frame(width: tabItem.width, height: tabItem.height)
                        .position(x: tabItem.midX, y: tabItem.midY)
                        .allowsHitTesting(false)
                } else if let spot {
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(.white.opacity(0.9), lineWidth: 2)
                        .frame(width: spot.width, height: spot.height)
                        .position(x: spot.midX, y: spot.midY)
                        .allowsHitTesting(false)
                }
                bubble(anchor: anchor, size: size, insets: insets, width: width)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .onChange(of: selection) { old, tab in
            if tab == step.tab {
                haptic = Haptic(.tap)  // the tap the step waited for
            } else if index > 0, tab != GuidedTour.steps[index - 1].tab {
                selection = old  // any other tab: back to where the tour is (that change lands in neither branch)
            }
        }
        .onAppear {
            guard !motionReduced else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .animation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.4), value: waiting)
        .animation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.4), value: index)
    }

    /// The card with its pointer: below the anchor when it fits there, else above. When it fits on neither side (a
    /// tall target, such as a Review item or a Swipe profile), it sits at the top of the screen over the target's
    /// upper part, without a pointer, so the target's buttons stay in view. Without an anchor, at the bottom.
    @ViewBuilder
    private func bubble(anchor: CGRect?, size: CGSize, insets: UIEdgeInsets, width: CGFloat) -> some View {
        let card = GuidedTourCard(index: $index, haptic: $haptic, waiting: waiting, finish: finish)
            .frame(width: width)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
        let gap: CGFloat = 14
        if let anchor {
            let top = insets.top + 8
            let bottom = size.height - 21 - 62 - 12  // above the tab bar
            let fitsBelow = anchor.maxY + gap + cardHeight <= bottom
            let fitsAbove = anchor.minY - gap - cardHeight >= top
            let centerX = min(max(anchor.midX, width / 2 + 16), size.width - width / 2 - 16)
            let pointerX = min(max(anchor.midX, centerX - width / 2 + 30), centerX + width / 2 - 30)
            let cardY = fitsBelow ? anchor.maxY + gap : fitsAbove ? anchor.minY - gap - cardHeight : top
            ZStack(alignment: .topLeading) {
                if fitsBelow || fitsAbove {
                    // Glass of its own, not in a container with the card: a shared container drew its glass over
                    // the card's text and blurred it.
                    Color.clear
                        .frame(width: 22, height: 11)
                        .glassEffect(.regular, in: Pointer(up: fitsBelow))
                        .position(x: pointerX, y: fitsBelow ? anchor.maxY + gap - 5 : anchor.minY - gap + 5)
                }
                card.offset(x: centerX - width / 2, y: cardY)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        } else {
            card
                .frame(width: size.width, height: size.height - insets.bottom - 90, alignment: .bottom)
        }
    }

    /// The spotlight target in this view's coordinates, padded, or nil when it is not on screen.
    private func target(in size: CGSize, origin: CGPoint) -> CGRect? {
        guard step.spotlit, let frame = spotlights.frames[step.tab] else { return nil }
        let local = frame.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -8, dy: -8)
        let visible = local.intersection(CGRect(origin: .zero, size: size))
        return visible.isNull || visible.height < 24 ? nil : visible
    }

    /// Dims all but `cutout`. Taps reach the app only through `catchless`: the tab bar, while a step waits for it.
    private func scrim(cutout: CGRect?, catchless: CGRect?, size: CGSize) -> some View {
        let screen = CGRect(origin: .zero, size: size).insetBy(dx: -200, dy: -200)
        var path = Path(screen)
        if let cutout {
            path.addRoundedRect(
                in: cutout, cornerSize: CGSize(width: min(20, cutout.height / 2), height: min(20, cutout.height / 2)))
        }
        var catcher = Path(screen)
        if let catchless { catcher.addRect(catchless) }
        return path
            .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
            .contentShape(catcher, eoFill: true)
            .accessibilityHidden(true)
    }

    /// The window's safe area: the overlay ignores it, so its own proxy reads zero.
    private static var windowInsets: UIEdgeInsets {
        let scene = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene
        return scene?.keyWindow?.safeAreaInsets ?? .zero
    }
}

/// The bubble's pointer: a small triangle, its tip up (the bubble is below its anchor) or down.
// `nonisolated`: `Shape` is not main-actor isolated, and the app defaults to the main actor.
nonisolated private struct Pointer: Shape {
    let up: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if up {
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

/// The tour's bubble for one step: its title, one or two sentences, step dots, Skip, and Next (Done on the last
/// step). While the step waits for its tab, the title reads "Next: Review", the text asks for the tap and there is
/// no Next.
struct GuidedTourCard: View {
    @Binding var index: Int
    /// Played by the host, which stays on screen when the card goes.
    @Binding var haptic: Haptic?
    let waiting: Bool
    let finish: () -> Void

    @Environment(\.motionReduced) private var motionReduced

    private var step: GuidedTour.Step { GuidedTour.steps[index] }
    private var isLast: Bool { GuidedTour.next(after: index) == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(waiting ? "Next: \(step.title)" : step.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(waiting ? step.prompt : step.body)
                    .fontDesign(.serif)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .id("\(index)-\(waiting)")
            .transition(motionReduced ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: 0.97)))
            HStack(spacing: 14) {
                dots
                Spacer()
                if !isLast || waiting {
                    Button("Skip") {
                        haptic = Haptic(.tap)
                        finish()
                    }
                    .font(.body.weight(.semibold))
                    .frame(minHeight: 44)
                }
                if !waiting {
                    Button(isLast ? "Done" : "Next") { advance() }
                        .buttonStyle(.primaryCapsule)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .background {
            // Clear glass, on a layer of its own behind the content: glass on the content would turn the black Next
            // capsule grey.
            Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 26))
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var dots: some View {
        HStack(spacing: 5) {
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
