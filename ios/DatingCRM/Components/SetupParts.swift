import SwiftUI
import UIKit

// The parts of the setup flow (docs/modules/setup.md): its haptics, Goodhour's messages (typing dots, then the whole
// line) and the user's sent replies, the typed question, the hour ring that shows progress, the color field behind the
// glass panel, and the panel's choice rows and segmented controls.

/// Setup's haptics, through UIKit's generators (`sensoryFeedback` did not play from the app root on the owner's
/// iPhone). Four feels: a very light tick per typed letter of a question, a soft tap when Goodhour's message lands,
/// a light tick per choice, a firmer tap on Continue.
/// They follow the Haptics switch (`HapticsSetting`) and the iPhone's own switches.
@MainActor
enum SetupHaptics {
    private static let letterGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let choiceGenerator = UISelectionFeedbackGenerator()
    private static let proceedGenerator = UIImpactFeedbackGenerator(style: .medium)

    /// The Haptics switch under You, shared with the rest of the app. Read each time: it can change any time.
    static var isOn: Bool { HapticsSetting.isOn }

    /// Intensity of a typed letter's tick: light enough that 35 a second read as texture, not a buzz.
    static let letterIntensity: CGFloat = 0.3

    /// One letter of Goodhour's line or a question appearing.
    static func letter() {
        guard isOn else { return }
        letterGenerator.impactOccurred(intensity: letterIntensity)
    }

    /// Goodhour's message replacing its typing dots, like a text arriving.
    static func received() {
        guard isOn else { return }
        letterGenerator.impactOccurred(intensity: 0.6)
    }

    /// A choice: an answer, an outcome chip, a segment, a source tile.
    static func choice() {
        guard isOn else { return }
        choiceGenerator.selectionChanged()
    }

    /// Continue, Skip or Finish later: moving on feels firmer than choosing.
    static func proceed() {
        guard isOn else { return }
        proceedGenerator.impactOccurred()
    }

    /// Warms the generators before a page types, so the first letters are not late.
    static func prepare() {
        letterGenerator.prepare()
        choiceGenerator.prepare()
    }
}

/// Text that types itself out fast, a letter at a time with a light tick each, then calls `finished`. With motion
/// reduced it shows at once, with no ticks. VoiceOver reads the whole text from the start.
struct TypedText: View {
    let text: String
    /// Starts typing when true, so a question can wait for Goodhour's line above it.
    var start = true
    var finished: () -> Void = {}

    /// About 35 letters a second.
    static let letterDelay: Duration = .milliseconds(28)

    @Environment(\.motionReduced) private var motionReduced
    @State private var shown = 0

    private var typed: AttributedString {
        var typed = AttributedString(text)
        if shown < text.count {
            let rest = typed.characters.index(typed.startIndex, offsetBy: shown)
            typed[rest..<typed.endIndex].foregroundColor = .clear
        }
        return typed
    }

    var body: some View {
        // The letters not typed yet are there but clear, so the lines wrap as they will in the end and nothing below
        // moves while it types.
        Text(typed)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .task(id: start) {
                guard start, shown < text.count else { return }
                if motionReduced {
                    shown = text.count
                } else {
                    SetupHaptics.prepare()
                    while shown < text.count {
                        guard (try? await Task.sleep(for: Self.letterDelay)) != nil else { return }
                        shown += 1
                        // Spaces are silent, so the ticks follow the words.
                        if text[text.index(text.startIndex, offsetBy: shown - 1)] != " " { SetupHaptics.letter() }
                    }
                }
                finished()
            }
    }
}

/// iMessage's bubble metrics: 17 pt body text, 12 by 8 pt padding, 18 pt corners, about three quarters of the
/// screen wide at most. The corner by the sender's side is tighter, where iMessage draws its tail.
enum MessageBubble {
    static let maxWidth: CGFloat = 290
    static let radius: CGFloat = 18
    static let tail: CGFloat = 5

    /// Goodhour's side: grey, on the left.
    static var received: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: tail, bottomTrailingRadius: radius, topTrailingRadius: radius)
    }

    /// The user's side: the label color (black in light mode, white in dark), like the Continue it came from.
    static var sent: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: radius, bottomTrailingRadius: tail, topTrailingRadius: radius)
    }
}

/// Three dots that pulse one after another, as in iMessage while the other side types.
struct TypingDots: View {
    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { dot in
                    // One wave every 1.2 s, each dot a little behind the one before.
                    let wave = (sin(time * 2 * .pi / 1.2 - Double(dot) * 0.8) + 1) / 2
                    Circle()
                        .fill(Color.secondaryText)
                        .frame(width: 8, height: 8)
                        .opacity(0.35 + 0.65 * wave)
                        .scaleEffect(0.85 + 0.15 * wave)
                }
            }
        }
        .frame(height: 22)
        .padding(.horizontal, 4)
        .accessibilityHidden(true)
    }
}

/// Goodhour's message: once `start` is true, typing dots in the bubble for a beat, then the whole line at once with a
/// soft tap, then `finished`. With motion reduced the line shows at once. VoiceOver reads the line from the start.
struct GoodhourMessage: View {
    let text: String
    var start = true
    var finished: () -> Void = {}

    @Environment(\.motionReduced) private var motionReduced
    @State private var typing = false
    @State private var shown = false

    /// How long the dots show: longer for a longer line, as if typed, but never a wait.
    private var typingTime: Duration {
        .milliseconds(Int(min(max(550 + Double(text.count) * 9, 800), 1500)))
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // The dots go at once and the line fades in, so the two never show over each other.
            if shown {
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)), removal: .identity))
            } else {
                TypingDots().transition(.identity)
            }
        }
        .font(.body)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemFill), in: MessageBubble.received)
        .frame(maxWidth: MessageBubble.maxWidth, alignment: .leading)
        .scaleEffect(typing || shown ? 1 : 0.6, anchor: .bottomLeading)
        .opacity(typing || shown ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .task(id: start) {
            guard start, !shown else { return }
            if motionReduced {
                shown = true
            } else {
                SetupHaptics.prepare()
                withAnimation(.spring(duration: 0.3, bounce: 0.2)) { typing = true }
                guard (try? await Task.sleep(for: typingTime)) != nil else { return }
                withAnimation(.spring(duration: 0.35, bounce: 0.15)) { shown = true }
                SetupHaptics.received()
                // Lets the bubble settle before the question starts under it.
                guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            }
            finished()
        }
    }
}

/// The user's answer as a sent text, right-aligned, in the label color.
struct SentMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.body)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.primary, in: MessageBubble.sent)
            .frame(maxWidth: MessageBubble.maxWidth, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// The hour mark as setup's progress: the ring draws clockwise from the dot as steps are passed, over a faint track,
/// and the dot lands once every step is done. The same geometry as `HourMark`.
struct ProgressMark: View, Animatable {
    /// From 0 (nothing drawn) to 1 (the full ring, and the dot).
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / 392
            let gap = 26.87
            let arc = (360 - 2 * gap) / 360
            ZStack {
                ring(unit: unit, gap: gap, to: arc).opacity(0.18)
                ring(unit: unit, gap: gap, to: arc * min(max(progress, 0), 1))
                Circle()
                    .fill(.accent)
                    .frame(width: 80 * unit, height: 80 * unit)
                    .offset(x: 168 * unit * sin(.pi / 6), y: -168 * unit * cos(.pi / 6))
                    .scaleEffect(progress >= 1 ? 1 : 0.01)
                    .opacity(progress >= 1 ? 1 : 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }

    private func ring(unit: CGFloat, gap: Double, to end: Double) -> some View {
        Circle()
            .trim(from: 0, to: end)
            .stroke(.primary, style: StrokeStyle(lineWidth: 56 * unit, lineCap: .round))
            .rotationEffect(.degrees(30 + gap - 90))
            .frame(width: 336 * unit, height: 336 * unit)
    }
}

/// Today's color field (indigo, amber and pink), low behind setup's glass panel so the glass has something to
/// bend. The brand kit's one gradient, carried from setup into Today. Each tap on setup (a choice, Continue, Skip, Back)
/// drifts the three lights to their next pose, as the welcome carousel's glow does. Plain black with motion reduced.
struct SetupGlow: View {
    /// Taps so far, or any number that changes on each tap.
    var step = 0

    @Environment(\.motionReduced) private var motionReduced

    /// One light: where its center sits in the field (unit square) and its radius.
    struct Light: Equatable {
        let x: CGFloat
        let y: CGFloat
        let radius: CGFloat
    }

    /// The indigo, amber and pink lights for each pose. The first is the field as it was before it moved.
    static let poses: [[Light]] = [
        [Light(x: 0.25, y: 0.62, radius: 260), Light(x: 0.8, y: 0.58, radius: 200), Light(x: 0.55, y: 0.95, radius: 180)],
        [Light(x: 0.7, y: 0.55, radius: 250), Light(x: 0.2, y: 0.7, radius: 190), Light(x: 0.4, y: 0.9, radius: 200)],
        [Light(x: 0.45, y: 0.7, radius: 280), Light(x: 0.85, y: 0.8, radius: 180), Light(x: 0.15, y: 0.5, radius: 170)],
        [Light(x: 0.15, y: 0.75, radius: 240), Light(x: 0.6, y: 0.5, radius: 210), Light(x: 0.85, y: 0.95, radius: 190)],
    ]

    static func pose(_ step: Int) -> [Light] {
        poses[(step % poses.count + poses.count) % poses.count]
    }

    private static let colors: [Color] = [
        .accent.opacity(0.42), Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.26),
        Color(red: 0.93, green: 0.28, blue: 0.6).opacity(0.18),
    ]

    var body: some View {
        if !motionReduced {
            GeometryReader { proxy in
                let lights = Self.pose(step)
                ZStack {
                    ForEach(lights.indices, id: \.self) { i in
                        let light = lights[i]
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Self.colors[i], .clear], center: .center, startRadius: 0,
                                    endRadius: light.radius)
                            )
                            .frame(width: light.radius * 2, height: light.radius * 2)
                            .position(x: proxy.size.width * light.x, y: proxy.size.height * light.y)
                    }
                }
            }
            .frame(height: 560)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .animation(.smooth(duration: 1.1), value: step)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    /// The setup panel's Liquid Glass: the answers and Continue together at the bottom of each page. The glass is on
    /// a clear layer of its own behind the content: glass on the content turns the black Continue capsule grey (as in
    /// `GuidedTour` and `DraftComposer`).
    func setupPanel() -> some View {
        padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .background { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 32)) }
    }
}

/// One answer in the panel: a round check, a title and a line under it. A light tick when chosen.
struct ChoiceRow: View {
    let title: String
    var detail: String?
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button {
            SetupHaptics.choice()
            choose()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.primary : Color.secondaryText)
                    // Swaps at once: an animated replace left the old check on for a beat after another was picked.
                    .contentTransition(.identity)
                    .transaction { $0.animation = nil }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail {
                        Text(detail).font(.subheadline).foregroundStyle(.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A full-width segmented control, 44 pt tall, with a light tick on each change. For autonomy levels.
struct SegmentedChoice<Value: Hashable>: View {
    let options: [Value]
    let title: (Value) -> String
    @Binding var selection: Value
    var label: String

    @Namespace private var thumb
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility text sizes the segments stack, so no title is cut short.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(options, id: \.self) { value in
                let selected = value == selection
                Button {
                    guard !selected else { return }
                    SetupHaptics.choice()
                    withAnimation(.snappy(duration: 0.25)) { selection = value }
                } label: {
                    Text(title(value))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(selected ? Color(uiColor: .systemBackground) : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 9).fill(.primary).matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label): \(title(value))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 12))
    }
}
