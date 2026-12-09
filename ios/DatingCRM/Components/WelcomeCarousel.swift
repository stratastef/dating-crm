import SwiftUI
import UIKit

/// The welcome carousel: four full-screen pages on the brand glow that open onboarding, each one idea with a small
/// moving drawing of the real screen. A new account sees it after the welcome and before setup; You > Help > Replay
/// the tour shows it again before the guided tour. Swipe or Continue moves on, Skip or Start ends it. The glow moves
/// to a new pose on every page turn.
struct WelcomeCarousel: View {
    struct Page: Equatable {
        let art: Art
        let title: String
        let body: String
    }

    enum Art { case mark, review, pipeline, autonomy }

    static let pages: [Page] = [
        Page(
            art: .mark, title: "Your dating life, in one calm place.",
            body: "Goodhour keeps your chats, matches and dates together, and tells you what needs you."),
        Page(
            art: .review, title: "Replies wait for your Send.",
            body: "Goodhour drafts them in your voice and they wait in Review. With Copilot, nothing reaches a match until you send it."),
        Page(
            art: .pipeline, title: "Every match, in order.",
            body: "The Pipeline groups your matches by who acts next, so no good chat goes quiet by accident."),
        Page(
            art: .autonomy, title: "You set how much it does alone.",
            body: "Job by job: Off, Copilot or Autopilot. Change it any time, and Pause stops everything at once."),
    ]

    let finish: () -> Void

    @Environment(\.motionReduced) private var motionReduced
    @State private var page = 0
    /// Page turns so far, by swipe or Continue: each one moves the glow to its next pose.
    @State private var turns = 0
    /// Continue turned the page, so its own firmer haptic has played and the page turn plays none.
    @State private var turnedByButton = false
    @State private var haptic: Haptic?

    private var isLast: Bool { page == Self.pages.count - 1 }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            CarouselGlow(step: turns).ignoresSafeArea()
            TabView(selection: $page) {
                ForEach(Self.pages.indices, id: \.self) { i in
                    CarouselPage(page: Self.pages[i], active: i == page).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            controls
        }
        .haptic(haptic)
        .onChange(of: page) {
            turns += 1
            if turnedByButton {
                turnedByButton = false
            } else {
                haptic = Haptic(.tap)
            }
        }
        .onAppear { CarouselHaptics.prepare() }
    }

    private var controls: some View {
        VStack(spacing: 18) {
            HStack(spacing: 6) {
                ForEach(Self.pages.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                        .frame(width: i == page ? 16 : 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Page \(page + 1) of \(Self.pages.count)")
            Button(isLast ? "Start" : "Continue") {
                if isLast {
                    haptic = Haptic(.press)
                    finish()
                } else {
                    // Continue feels firmer than a swipe, as in setup.
                    SetupHaptics.proceed()
                    turnedByButton = true
                    withAnimation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.4)) { page += 1 }
                }
            }
            .buttonStyle(.primaryCapsule)
            Button("Skip") {
                SetupHaptics.proceed()
                finish()
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(.secondaryText)
            .frame(minHeight: 44)
            .opacity(isLast ? 0 : 1)
            .disabled(isLast)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 8)
        .animation(.easeInOut(duration: 0.2), value: page)
    }
}

/// One page: the drawing in the upper half, then the title and one or two sentences in New York. The drawing moves
/// only while its page is the one showing.
private struct CarouselPage: View {
    let page: WelcomeCarousel.Page
    let active: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer(minLength: 0)
            art
                .frame(maxWidth: .infinity, minHeight: 280, maxHeight: 340)
            Text(page.title)
                .font(.largeTitle.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(page.body)
                .font(.title3)
                .fontDesign(.serif)
                .foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Color.clear.frame(height: 150)  // the controls
        }
        .padding(.horizontal, 28)
        .padding(.top, 24)
    }

    @Environment(\.welcomeHandoff) private var handoff

    @ViewBuilder private var art: some View {
        switch page.art {
        case .mark:
            // The welcome's mark glides into this one: report where it is, and stay hidden until it has landed.
            HourMark().frame(width: 96, height: 96)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { handoff?.target = $0 }
                .opacity(handoff.map { $0.landed } ?? true ? 1 : 0)
        case .review:
            ReviewArt(active: active).rotationEffect(.degrees(-3))
        case .pipeline:
            PipelineArt(active: active).rotationEffect(.degrees(2))
        case .autonomy:
            AutonomyArt(active: active).rotationEffect(.degrees(-2))
        }
    }
}

// MARK: - The moving drawings

/// The light haptic under each beat of a drawing: a draft landing, Send pressed, a match moving, a level changing.
/// Light and sparse, about one a second, so it reads as the drawing touching the glass, not a buzz. Follows the
/// Haptics switch; none with motion reduced, since the drawings hold still then.
@MainActor
enum CarouselHaptics {
    private static let generator = UIImpactFeedbackGenerator(style: .light)

    /// The usual beat's strength; Pause turning on is a little firmer.
    static let beatIntensity: CGFloat = 0.5

    static func beat(_ intensity: CGFloat = beatIntensity) {
        guard HapticsSetting.isOn else { return }
        generator.impactOccurred(intensity: intensity)
    }

    static func prepare() { generator.prepare() }
}

/// Review: Goodhour types a reply under Mia's question, the draft waits with a dashed edge, Send presses, and the
/// draft turns into a sent text. On repeat. Still, it holds on the draft waiting.
private struct ReviewArt: View {
    let active: Bool

    enum Step { case drafting, waiting, pressed, sent }

    @Environment(\.motionReduced) private var motionReduced
    @State private var step = Step.waiting

    var body: some View {
        ArtCard {
            Text("Mia, 29").font(.headline)
            Text("Which exhibit?")
                .font(.subheadline)
                .padding(10)
                .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
            ZStack(alignment: .trailing) {
                if step == .drafting {
                    TypingDots()
                        .scaleEffect(0.75)
                        .padding(.horizontal, 4)
                        .background(Color.accent.opacity(0.14), in: .capsule)
                        .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .trailing)))
                } else {
                    let sent = step == .sent
                    Text("The Hockney one. Saturday?")
                        .font(.subheadline)
                        .foregroundStyle(sent ? Color(uiColor: .systemBackground) : Color.primary)
                        .padding(10)
                        .background {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(sent ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.accent.opacity(0.14)))
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Color.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                .opacity(sent ? 0 : 1)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .trailing)))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .trailing)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondaryText)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentTransition(.opacity)
            HStack(spacing: 8) {
                Text("Dismiss").frame(maxWidth: .infinity, minHeight: 32)
                    .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
                Text("Send").foregroundStyle(Color(uiColor: .systemBackground))
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(.primary, in: .capsule)
                    .scaleEffect(step == .pressed ? 0.9 : 1)
            }
            .font(.footnote.weight(.semibold))
            .opacity(step == .waiting || step == .pressed ? 1 : 0.35)
        }
        .task(id: active) {
            guard active, !motionReduced else {
                step = .waiting
                return
            }
            while true {
                move(to: .drafting)
                guard await pause(1100) else { return }
                move(to: .waiting)
                CarouselHaptics.beat()
                guard await pause(1400) else { return }
                move(to: .pressed)
                CarouselHaptics.beat()
                guard await pause(180) else { return }
                move(to: .sent)
                guard await pause(1500) else { return }
            }
        }
    }

    private var caption: String {
        switch step {
        case .drafting: "Goodhour is drafting"
        case .waiting, .pressed: "Waiting for your Send"
        case .sent: "Sent by you"
        }
    }

    private func move(to next: Step) {
        withAnimation(.spring(duration: next == .pressed ? 0.15 : 0.4, bounce: 0.2)) { step = next }
    }
}

/// The Pipeline: a new match lands in "Waiting for you", then Mia's reply goes out and her row moves down to
/// "Handled". The list fades and starts over. Still, it holds on the first state.
private struct PipelineArt: View {
    let active: Bool

    struct Row: Identifiable, Equatable {
        let id: String
        var line: String
        var waiting: Bool
    }

    private enum Entry: Identifiable {
        case header(String)
        case row(Row)

        var id: String {
            switch self {
            case .header(let title): "header " + title
            case .row(let row): row.id
            }
        }
    }

    static let rest = [
        Row(id: "Mia", line: "Reply ready in Review", waiting: true),
        Row(id: "Jonas", line: "Autopilot replied 10m ago", waiting: false),
        Row(id: "Lena", line: "Planned for 20:15", waiting: false),
    ]
    private static let noor = Row(id: "Noor", line: "New match. Opener ready", waiting: true)

    @Environment(\.motionReduced) private var motionReduced
    @State private var rows = rest
    @State private var shown = true

    var body: some View {
        ArtCard {
            // The tallest the list gets, hidden, so the card keeps one size as rows come and go.
            ZStack(alignment: .topLeading) {
                list([Self.noor] + Self.rest).hidden()
                list(rows).opacity(shown ? 1 : 0)
            }
        }
        .task(id: active) {
            guard active, !motionReduced else {
                rows = Self.rest
                shown = true
                return
            }
            while true {
                guard await pause(1000) else { return }
                withAnimation(.spring(duration: 0.45, bounce: 0.2)) { rows.insert(Self.noor, at: 0) }
                CarouselHaptics.beat()
                guard await pause(1400) else { return }
                withAnimation(.spring(duration: 0.55, bounce: 0.15)) {
                    var mia = rows.remove(at: 1)
                    mia.line = "You sent it just now"
                    mia.waiting = false
                    rows.insert(mia, at: 1)
                }
                CarouselHaptics.beat()
                guard await pause(1800) else { return }
                withAnimation(.easeOut(duration: 0.3)) { shown = false }
                guard await pause(320) else { return }
                rows = Self.rest
                withAnimation(.easeIn(duration: 0.3)) { shown = true }
            }
        }
    }

    private func list(_ rows: [Row]) -> some View {
        let entries: [Entry] =
            [.header("Waiting for you")] + rows.filter(\.waiting).map(Entry.row)
            + [.header("Handled by autopilot")] + rows.filter { !$0.waiting }.map(Entry.row)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(entries) { entry in
                switch entry {
                case .header(let title):
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(title == "Waiting for you" ? AnyShapeStyle(.accent) : AnyShapeStyle(.primary))
                        .padding(.top, title == "Waiting for you" ? 0 : 4)
                case .row(let row):
                    ArtRow(initial: String(row.id.prefix(1)), name: row.id, line: row.line)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .topLeading)))
                }
            }
        }
    }
}

/// Autonomy: Profiles goes from Off to Copilot, then Chat to Autopilot, each level lighting as it changes; then
/// Pause turns on and everything dims, and turns off again as the levels go back. Still, it holds on the first state.
private struct AutonomyArt: View {
    let active: Bool

    static let rest = ["Chat": "Copilot", "Swipe": "Copilot", "Profiles": "Off"]
    private static let jobs = ["Chat", "Swipe", "Profiles"]

    @Environment(\.motionReduced) private var motionReduced
    @State private var levels = rest
    /// The job whose level just changed, lit for a moment.
    @State private var changed: String?
    @State private var paused = false

    var body: some View {
        ArtCard {
            ForEach(Self.jobs, id: \.self) { job in
                let level = levels[job] ?? "Off"
                HStack {
                    Text(job).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(level)
                        .font(.subheadline)
                        .foregroundStyle(level == "Off" ? AnyShapeStyle(.secondaryText) : AnyShapeStyle(.accent))
                        .contentTransition(.numericText())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.accent.opacity(changed == job ? 0.16 : 0), in: .capsule)
                }
                .frame(minHeight: 30)
                .opacity(paused ? 0.35 : 1)
                Divider()
            }
            HStack {
                Text(paused ? "Paused" : "Pause all")
                    .font(.subheadline.weight(.semibold))
                    .contentTransition(.opacity)
                Spacer()
                // A switch.
                Capsule()
                    .fill(paused ? AnyShapeStyle(.accent) : AnyShapeStyle(Color(uiColor: .tertiarySystemFill)))
                    .frame(width: 44, height: 26)
                    .overlay(alignment: paused ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 22, height: 22).padding(.horizontal, 2)
                    }
            }
            .frame(minHeight: 30)
        }
        .task(id: active) {
            guard active, !motionReduced else {
                levels = Self.rest
                changed = nil
                paused = false
                return
            }
            while true {
                guard await pause(1000) else { return }
                set("Profiles", to: "Copilot")
                guard await pause(1100) else { return }
                set("Chat", to: "Autopilot")
                guard await pause(1200) else { return }
                withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                    changed = nil
                    paused = true
                }
                CarouselHaptics.beat(0.8)
                guard await pause(1500) else { return }
                withAnimation(.spring(duration: 0.4, bounce: 0.15)) {
                    paused = false
                    levels = Self.rest
                }
                CarouselHaptics.beat()
            }
        }
    }

    private func set(_ job: String, to level: String) {
        withAnimation(.snappy(duration: 0.3)) {
            levels[job] = level
            changed = job
        }
        CarouselHaptics.beat()
    }
}

/// A small screen drawing on a solid card.
private struct ArtCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14)
            .frame(width: 270, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 22))
            .shadow(color: .black.opacity(0.35), radius: 20, y: 12)
            .accessibilityHidden(true)
    }
}

private struct ArtRow: View {
    let initial: String
    let name: String
    let line: String

    var body: some View {
        HStack(spacing: 10) {
            Text(initial)
                .fontDesign(.serif)
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color.accent.opacity(0.55), in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline.weight(.semibold))
                Text(line).font(.caption).foregroundStyle(.secondaryText)
                    .contentTransition(.opacity)
            }
        }
    }
}

/// Waits, and says false once the drawing has stopped (its page turned away or the carousel closed).
private func pause(_ milliseconds: Int) async -> Bool {
    (try? await Task.sleep(for: .milliseconds(milliseconds))) != nil
}

// MARK: - The glow

/// The brand glow behind the pages: accent at the top fading into the page, the same palette as Today's field. Each
/// page turn moves it to the next of four poses: its inner points drift and the indigo, pink and amber trade places.
/// With motion reduced the points stay put and only the colors cross-fade.
struct CarouselGlow: View {
    /// Page turns so far.
    let step: Int

    struct Pose: Equatable {
        /// The top row's middle point and the middle row's three points, in the unit square.
        let points: [SIMD2<Float>]
        /// The top row's three colors, then the middle row's.
        let colors: [Color]
    }

    private static let pink = Color(red: 0.93, green: 0.28, blue: 0.6)
    private static let amber = Color(red: 0.96, green: 0.62, blue: 0.04)

    static let poses: [Pose] = [
        Pose(
            points: [[0.5, 0], [0, 0.45], [0.5, 0.5], [1, 0.4]],
            colors: [
                .accent.opacity(0.6), .accent.opacity(0.4), pink.opacity(0.4),
                .accent.opacity(0.2), .accent.opacity(0.12), pink.opacity(0.15),
            ]),
        Pose(
            points: [[0.3, 0], [0, 0.55], [0.35, 0.58], [1, 0.32]],
            colors: [
                pink.opacity(0.45), .accent.opacity(0.5), .accent.opacity(0.35),
                pink.opacity(0.16), .accent.opacity(0.2), .accent.opacity(0.1),
            ]),
        Pose(
            points: [[0.7, 0], [0, 0.35], [0.62, 0.45], [1, 0.55]],
            colors: [
                .accent.opacity(0.45), amber.opacity(0.32), .accent.opacity(0.6),
                .accent.opacity(0.14), amber.opacity(0.12), .accent.opacity(0.22),
            ]),
        Pose(
            points: [[0.45, 0], [0, 0.5], [0.45, 0.38], [1, 0.6]],
            colors: [
                .accent.opacity(0.55), pink.opacity(0.35), amber.opacity(0.28),
                .accent.opacity(0.2), pink.opacity(0.14), amber.opacity(0.1),
            ]),
    ]

    static func pose(_ step: Int) -> Pose {
        poses[(step % poses.count + poses.count) % poses.count]
    }

    @Environment(\.motionReduced) private var motionReduced

    var body: some View {
        let page = Color(uiColor: .systemBackground)
        let pose = Self.pose(step)
        let inner = motionReduced ? Self.poses[0].points : pose.points
        MeshGradient(
            width: 3, height: 3,
            points: [[0, 0], inner[0], [1, 0], inner[1], inner[2], inner[3], [0, 1], [0.5, 1], [1, 1]],
            colors: pose.colors + [page, page, page]
        )
        .animation(motionReduced ? .easeInOut(duration: 0.3) : .smooth(duration: 1.1), value: step)
        .accessibilityHidden(true)
    }
}
