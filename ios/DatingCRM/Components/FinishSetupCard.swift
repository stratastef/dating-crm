import SwiftUI

/// Setup opened from Today, on the page of the row tapped (nil: the first step left).
struct SetupOpening: Identifiable {
    let id = UUID()
    let start: SetupPage?
}

/// Finish setup on Today, under the count: the hour ring drawn as far as setup has come, the steps left as rows
/// (the next one highlighted), and the finished ones folded into one quiet line. A row opens setup on its page; the
/// cross hides the card. On the same Liquid Glass as setup's panel.
struct FinishSetupCard: View {
    let client: APIClient
    /// From Today's summary; a change reloads the rows.
    let stepsLeft: Int
    let open: (SetupPage?) -> Void
    let dismiss: () -> Void

    @State private var steps: [SetupStep] = []
    @Environment(\.motionReduced) private var motionReduced
    /// The ring's side, and the width of the icon column every row shares, so the step circles and the done check
    /// sit under the ring and all the text starts on one edge. Grows with Dynamic Type.
    @ScaledMetric(relativeTo: .headline) private var mark: CGFloat = 40
    private let gap: CGFloat = 12

    private var ordered: [SetupStep] {
        SetupStep.Step.flowOrder.compactMap { step in steps.first { $0.step == step } }
    }
    private var left: [SetupStep] { ordered.filter { !$0.done } }
    private var done: [SetupStep] { ordered.filter(\.done) }
    private var total: Int { max(steps.count, stepsLeft) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: gap) {
                ProgressMark(progress: total == 0 ? 0 : Double(total - stepsLeft) / Double(total))
                    .frame(width: mark, height: mark)
                    .animation(motionReduced ? nil : .easeOut(duration: 0.8).delay(0.2), value: stepsLeft)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Finish setup").font(.title3.weight(.semibold))
                    Text(stepsLeft == 1 ? "1 step left" : "\(stepsLeft) steps left")
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: dismiss) {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("Hide Finish setup")
            }
            .padding(.bottom, 6)
            ForEach(left, id: \.step) { step in
                Button {
                    SetupHaptics.choice()
                    open(SetupPage.allCases.first { $0.step == step.step })
                } label: {
                    HStack(spacing: gap) {
                        Image(systemName: "circle")
                            .foregroundStyle(.secondaryText)
                            .frame(width: mark)
                        Text(step.step.title)
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondaryText)
                            .padding(.trailing, 8)
                    }
                    .padding(.vertical, 6)  // wrapped rows at large text sizes keep a gap between them
                    .frame(minHeight: 44)
                    // The next step: a tint as wide as the card's content, edge aligned with the ring.
                    .background(
                        step.step == left.first?.step ? Color.primary.opacity(0.07) : .clear,
                        in: .rect(cornerRadius: 12))
                    .contentShape(.rect)
                }
                .accessibilityHint("Opens setup on this step")
            }
            if steps.isEmpty {
                // Before the rows load, or if they don't: one row that opens setup on the first step left.
                Button { open(nil) } label: {
                    Text("Continue setup")
                        .font(.subheadline)
                        .padding(.leading, mark + gap)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
            }
            if !done.isEmpty {
                // Same icon column, text edge and 44 pt pitch as the step rows.
                HStack(spacing: gap) {
                    Image(systemName: "checkmark.circle.fill").frame(width: mark)
                    Text("\(done.count) done: " + done.map { $0.step.title.lowercased() }.joined(separator: ", "))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
                .foregroundStyle(.secondaryText)
                .padding(.vertical, 6)
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
            }
        }
        // Several buttons in one card: plain, so each takes only its own taps.
        .buttonStyle(.plain)
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .task(id: stepsLeft) {
            if let loaded = try? await client.setup() { steps = loaded }
        }
    }
}
