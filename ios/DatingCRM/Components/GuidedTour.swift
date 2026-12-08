import SwiftUI

/// The guided tour: a card above the tab bar that walks a first-time user through the five tabs, switching to each one
/// as it goes. It shows once on this phone after sign-in (after setup for a new account); Skip ends it at any step,
/// and You > Replay the tour shows it again. `MainTabView` hosts it.
extension EnvironmentValues {
    /// True while something covers the app at launch or sign-in (the splash), so the guided tour waits for it to
    /// close instead of starting underneath. `DatingCRMApp` sets it.
    @Entry var tourHeld = false
}

enum GuidedTour {
    struct Step: Equatable {
        let tab: MainTabView.AppTab
        let symbol: String
        let title: String
        let body: String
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
            body: "A quick look at the five tabs. Skip it any time, and replay it from You."),
        Step(
            tab: .today, symbol: "calendar",
            title: "Today",
            body: "The big number is what waits on you. Below it are today's dates, overdue next actions and chats gone quiet."),
        Step(
            tab: .review, symbol: "checklist",
            title: "Review",
            body: "Drafts written in your voice wait here. Edit one, then Send or Copy it. Nothing reaches a match until you do."),
        Step(
            tab: .pipeline, symbol: "person.2",
            title: "Pipeline",
            body: "Every match, grouped by who acts next: you, autopilot or them. Tap a card to see the chat."),
        Step(
            tab: .swipe, symbol: "rectangle.stack",
            title: "Swipe",
            body: "With Copilot on, Goodhour suggests Like or Pass for each profile and says why. You make the call."),
        Step(
            tab: .you, symbol: "person.crop.circle",
            title: "You",
            body: "Set how much Goodhour does alone, job by job, and Pause it all with one switch. Your dashboard lives here too."),
    ]

    /// The step after `index`, or nil when `index` is the last one and the tour is over.
    static func next(after index: Int) -> Int? {
        index + 1 < steps.count ? index + 1 : nil
    }
}

/// The tour's card for one step: the tab's symbol, its name, one or two sentences, step dots, and Skip, Back and
/// Next (Done on the last step). Swiping the card left or right also moves through the steps.
struct GuidedTourCard: View {
    @Binding var index: Int
    /// Played by the host, which stays on screen when the card goes.
    @Binding var haptic: Haptic?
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
                .opacity(isLast ? 0 : 1)
                .disabled(isLast)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(step.title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(step.body)
                    .fontDesign(.serif)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .id(index)
            .transition(motionReduced ? AnyTransition.opacity : AnyTransition.asymmetric(
                insertion: AnyTransition.move(edge: .trailing).combined(with: .opacity),
                removal: AnyTransition.move(edge: .leading).combined(with: .opacity)))
            HStack(spacing: 12) {
                dots
                Spacer()
                if index > 0 {
                    Button("Back") { go(to: index - 1) }
                        .buttonStyle(.secondaryCapsule)
                        .fixedSize()
                }
                Button(isLast ? "Done" : "Next") { advance() }
                    .buttonStyle(.primaryCapsule)
                    .fixedSize()
            }
        }
        .padding(20)
        .clipped()
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 30).onEnded { drag in
                if drag.translation.width < -50 { advance() }
                if drag.translation.width > 50, index > 0 { go(to: index - 1) }
            }
        )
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
            go(to: next)
        } else {
            haptic = Haptic(.done)
            finish()
        }
    }

    private func go(to newIndex: Int) {
        haptic = Haptic(.tick)
        withAnimation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.35)) { index = newIndex }
    }
}
