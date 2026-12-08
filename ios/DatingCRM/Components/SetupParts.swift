import SwiftUI
import UIKit

// The parts of the setup flow (docs/modules/setup.md): its haptics, Goodhour's typed lines, the hour ring that
// shows progress, the color field behind the glass panel, and the panel's choice rows and segmented controls.

/// Setup's haptics, through UIKit's generators (`sensoryFeedback` did not play from the app root on the owner's
/// iPhone). Three feels: a very light tick per typed letter, a light tick per choice, a firmer tap on Continue.
/// They follow the Haptics switch (`haptics` in UserDefaults, on unless turned off) and the iPhone's own switches.
@MainActor
enum SetupHaptics {
    private static let letterGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let choiceGenerator = UISelectionFeedbackGenerator()
    private static let proceedGenerator = UIImpactFeedbackGenerator(style: .medium)

    /// The Haptics switch under You, shared with the rest of the app. Read each time: it can change any time.
    static var isOn: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }

    /// Intensity of a typed letter's tick: light enough that 35 a second read as texture, not a buzz.
    static let letterIntensity: CGFloat = 0.3

    /// One letter of Goodhour's line or a question appearing.
    static func letter() {
        guard isOn else { return }
        letterGenerator.impactOccurred(intensity: letterIntensity)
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
/// bend. The brand kit's one gradient, carried from setup into Today. Plain black with motion reduced.
struct SetupGlow: View {
    @Environment(\.motionReduced) private var motionReduced

    var body: some View {
        if !motionReduced {
            ZStack {
                RadialGradient(
                    colors: [.accent.opacity(0.42), .clear], center: UnitPoint(x: 0.25, y: 0.62), startRadius: 0,
                    endRadius: 260)
                RadialGradient(
                    colors: [Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.26), .clear],
                    center: UnitPoint(x: 0.8, y: 0.58), startRadius: 0, endRadius: 200)
                RadialGradient(
                    colors: [Color(red: 0.93, green: 0.28, blue: 0.6).opacity(0.18), .clear],
                    center: UnitPoint(x: 0.55, y: 0.95), startRadius: 0, endRadius: 180)
            }
            .frame(height: 560)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    /// The setup panel's Liquid Glass: the answers and Continue together at the bottom of each page.
    func setupPanel() -> some View {
        padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .glassEffect(.regular, in: .rect(cornerRadius: 32))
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
                    .contentTransition(.symbolEffect(.replace))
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

    var body: some View {
        HStack(spacing: 0) {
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
