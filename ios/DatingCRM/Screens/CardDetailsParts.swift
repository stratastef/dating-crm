import SwiftUI

// The pieces of a card's Details page (`CardDetailView.details`): rounded groups like You and Autopilot, with the
// Next up card on top (`NextUp`). The card itself owns the data and the saves; these only show it and report taps.

extension View {
    /// One rounded group of the Details page.
    func detailsGroup() -> some View {
        padding(.horizontal, 15)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
    }
}

/// A group's small grey title, with an optional trailing word ("in 2 days") or control.
struct GroupLabel<Trailing: View>: View {
    let title: String
    /// A symbol before the title: the sparkles on what Goodhour wrote.
    var icon: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).foregroundStyle(.accent) }
            Text(title)
            Spacer(minLength: 8)
            trailing
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondaryText)
    }
}

extension GroupLabel where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// Goodhour's one offer on the Next up card, in the dashed style of a draft (it waits on the user): a line and a
/// button.
struct NextUpOffer {
    let text: String
    let button: String
    let run: () async -> Void
}

struct OfferRow: View {
    let offer: NextUpOffer
    var busy = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(.accent)
            Text(offer.text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task { await offer.run() }
            } label: {
                if busy {
                    ProgressView().controlSize(.small).frame(minWidth: 60)
                } else {
                    Text(offer.button)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(uiColor: .systemBackground))
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(Color.primary, in: .capsule)
            .disabled(busy)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Goodhour suggests: \(offer.text)")
    }
}

/// A chip on a plan: its day ("Thu, Dec 11") with ✕ to clear, or a dashed "Add date" when there is none.
struct DateChip: View {
    let day: Date?
    let pick: () -> Void
    let clear: () -> Void

    var body: some View {
        if let day {
            HStack(spacing: 6) {
                Button(action: pick) {
                    Label(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), systemImage: "calendar")
                }
                .accessibilityHint("Changes the day")
                Button(action: clear) {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondaryText)
                }
                .accessibilityLabel("Clear the day")
            }
            .chip()
        } else {
            Button(action: pick) {
                Label("Add date", systemImage: "plus")
            }
            .chip(dashed: true)
        }
    }
}

extension View {
    /// A small capsule on a plan: a filled chip, or a dashed one for what is not there yet.
    func chip(dashed: Bool = false) -> some View {
        font(.subheadline.weight(dashed ? .regular : .semibold))
            .foregroundStyle(dashed ? Color.secondaryText : Color.primary)
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background {
                if dashed {
                    Capsule().strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                } else {
                    Capsule().fill(Color(uiColor: .tertiarySystemFill))
                }
            }
    }
}

/// The two actions under a Next up card, split by a hairline: Add to Calendar and Done, or Open chat.
struct CardActions<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Divider().padding(.horizontal, -15)
            HStack(spacing: 0) { content }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.plain)
                .frame(minHeight: 44)
        }
        .padding(.bottom, -14)
        .padding(.top, 2)
    }
}

/// The five ratings in a row, as tiles: the number over its word. Picks a rating; a tap on the picked one keeps it.
/// `compact` is the Pipeline's and Today's row: numbers only, lower, so the row stays a row.
struct RatingRow: View {
    @Binding var rating: Int?
    var compact = false
    @State private var taps = 0

    private static let words = [1: "Bad", 2: "Meh", 3: "Fine", 4: "Good", 5: "Great"]

    /// What each rating means, so a rating means the same thing each time. VoiceOver reads it with the number.
    static let anchors = [
        1: "Bad: I won't see them again",
        2: "Meh: probably not again",
        3: "Fine: not sure about another",
        4: "Good: I'd like another date",
        5: "Great: I want another date soon",
    ]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...5, id: \.self) { value in
                let picked = rating == value
                Button {
                    rating = value
                    taps += 1
                } label: {
                    VStack(spacing: 1) {
                        Text("\(value)").font(compact ? .subheadline.bold() : .headline).monospacedDigit()
                        if !compact {
                            Text(Self.words[value] ?? "").font(.caption2.weight(.semibold))
                                .foregroundStyle(picked ? Color(uiColor: .systemBackground).opacity(0.7) : .secondaryText)
                        }
                    }
                    .foregroundStyle(picked ? Color(uiColor: .systemBackground) : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: compact ? 36 : 50)
                    .background(
                        picked ? Color.primary : Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: compact ? 9 : 12)
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(value), \(Self.anchors[value] ?? "")")
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
        .haptic(.tick, trigger: taps)
    }
}

/// The stage as a six-step track (Archived is left out; an archived card shows the track grey), with the day the
/// card reached each step it has passed, and the stage menu on the right of the title.
struct StageTrack: View {
    let card: Card
    @Binding var stage: Stage

    private static let steps: [(Stage, String)] = [
        (.matched, "Matched"), (.chatting, "Chatting"), (.numberSwapped, "Number"), (.dateSet, "Date set"),
        (.dated, "Dated"), (.seeingThem, "Seeing"),
    ]

    var body: some View {
        let current = Self.steps.firstIndex { $0.0 == card.stage }
        VStack(alignment: .leading, spacing: 12) {
            GroupLabel(title: "Stage") {
                Picker("Stage", selection: $stage) {
                    ForEach(Stage.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(.primary)
                .fixedSize()
                .padding(.vertical, -8)
            }
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    let passed = current.map { index <= $0 } ?? false
                    let leads = current.map { index < $0 } ?? false
                    let now = index == current
                    let grey = Color(uiColor: .systemGray4)
                    VStack(spacing: 5) {
                        ZStack {
                            // The line to the step before and to the one after, filled up to the current step.
                            HStack(spacing: 0) {
                                line(index == 0 ? Color.clear : passed ? Color.primary : grey)
                                line(index == Self.steps.count - 1 ? Color.clear : leads ? Color.primary : grey)
                            }
                            Circle()
                                .fill(passed ? Color.primary : grey)
                                .frame(width: now ? 12 : 10, height: now ? 12 : 10)
                                .overlay { if now { Circle().stroke(Color.primary.opacity(0.25), lineWidth: 4) } }
                        }
                        .frame(height: 14)
                        Text(step.1)
                            .font(.caption2.weight(now ? .bold : .regular))
                            .foregroundStyle(passed ? Color.primary : Color.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if passed, let day = card.reached(step.0) {
                            Text(day.formatted(.dateTime.month(.abbreviated).day()))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(trackLabel(current))
        }
    }

    private func line(_ color: Color) -> some View {
        Rectangle().fill(color).frame(height: 2)
    }

    private func trackLabel(_ current: Int?) -> String {
        guard let current else { return "\(card.stage.title)" }
        let since = card.reached(card.stage).map { ", since \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return "Step \(current + 1) of \(Self.steps.count): \(card.stage.title)\(since)"
    }
}

/// When a plan happens: the day its words name first, then tomorrow and this weekend, then a calendar.
struct WhenSheet: View {
    let found: PlanDate.Found?
    let day: Date?
    let picked: (Date) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let found, RelativeTime.daysFrom(.now, to: found.date) >= 0 {
                        pick(found.date, "From your words", icon: "sparkles")
                    }
                    pick(Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now, "Tomorrow", icon: "sun.max")
                    pick(nextSaturday, "This weekend", icon: "calendar")
                }
                Section {
                    DatePicker(
                        "Day", selection: Binding(get: { day ?? .now }, set: { picked(Calendar.current.startOfDay(for: $0)) }),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("When is it?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var nextSaturday: Date {
        let calendar = Calendar.current
        return calendar.nextDate(after: .now, matching: DateComponents(weekday: 7), matchingPolicy: .nextTime) ?? .now
    }

    private func pick(_ date: Date, _ title: String, icon: String) -> some View {
        Button {
            picked(Calendar.current.startOfDay(for: date))
            dismiss()
        } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .foregroundStyle(.secondaryText)
            }
        }
        .tint(.primary)
    }
}

/// The card's three pages as named tabs under the name, replacing three unnamed dots: a tap shows that page.
struct PageTabs: View {
    @Binding var page: CardDetailView.Page

    var body: some View {
        HStack(spacing: 2) {
            ForEach(CardDetailView.Page.allCases, id: \.self) { each in
                let shown = each == page
                Button {
                    withAnimation(.snappy) { page = each }
                } label: {
                    Text(each.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(shown ? Color(uiColor: .systemBackground) : Color.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background { if shown { Capsule().fill(Color.primary) } }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(shown ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
        .animation(.snappy, value: page)
    }
}
