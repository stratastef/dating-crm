import SwiftUI

// The pieces of the Pipeline (`PipelineView`): its filter chips, a group's title row and its rows. The view owns the
// data and the saves; these only show it and report taps.

/// What the chips above the groups keep: every card, hot leads, or one dating app's cards.
enum PipelineFilter: Hashable {
    case all, hot
    case app(String)

    func keeps(_ card: Card) -> Bool {
        switch self {
        case .all: true
        case .hot: card.hot
        case .app(let app): card.app == app
        }
    }
}

/// The filter chips: All, Hot when there is a hot lead, then each app the cards come from, most cards first, and
/// search last. Search swaps the chips for a name field.
struct PipelineChips: View {
    let cards: [Card]
    @Binding var filter: PipelineFilter
    @Binding var query: String
    @Binding var searching: Bool
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if searching {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondaryText)
                        TextField("Name", text: $query)
                            .focused($focused)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
                    Button("Cancel") {
                        query = ""
                        withAnimation(.snappy) { searching = false }
                    }
                    .frame(minHeight: 44)
                }
                .onAppear { focused = true }
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        chip("All", count: cards.count, .all)
                        let hot = cards.filter(\.hot).count
                        if hot > 0 { chip("Hot", count: hot, .hot) }
                        // One app only is the same as All, so its chip would filter nothing.
                        if apps.count > 1 {
                            ForEach(apps, id: \.self) { app in chip(app.capitalized, count: nil, .app(app)) }
                        }
                        Button {
                            filter = .all
                            withAnimation(.snappy) { searching = true }
                        } label: {
                            Image(systemName: "magnifyingglass").font(.subheadline.weight(.semibold))
                                .frame(width: 40, height: 34)
                                .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Search by name")
                    }
                }
                .scrollIndicators(.hidden)
                // The chips scroll out to the screen's edges, past the groups' margins.
                .scrollClipDisabled()
            }
        }
    }

    /// The apps of the cards, most cards first.
    private var apps: [String] {
        Dictionary(grouping: cards, by: \.app).sorted { $0.value.count > $1.value.count || ($0.value.count == $1.value.count && $0.key < $1.key) }
            .map(\.key)
    }

    private func chip(_ title: String, count: Int?, _ value: PipelineFilter) -> some View {
        let on = filter == value
        return Button {
            withAnimation(.snappy) { filter = value }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                if let count { Text("\(count)").monospacedDigit() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(on ? Color(uiColor: .systemBackground) : Color.primary)
            .padding(.horizontal, 13)
            .frame(minHeight: 34)
            .background(on ? Color.primary : Color(uiColor: .tertiarySystemFill), in: .capsule)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .haptic(.tick, trigger: on)
    }
}

extension PipelineGroup {
    /// What the group means, in one line under its title.
    var explainer: String? {
        switch group {
        case "waiting_for_you": "These need you: a reply, a draft to check, a date to rate."
        case "handled_by_autopilot": "Goodhour is writing; you'll see it in Review or the chat."
        case "waiting_for_them": "You wrote last. Nothing to do until they answer."
        case "texting_off_app": "You moved off the app. The plan lives here."
        case "snoozed": "Out of the way until the day it says, or until they write."
        case "archived": "Done with. Swipe one to bring it back."
        default: nil
        }
    }
}

/// A group's title row, inside its rounded group: the title, the count, a chevron, and the explainer under them.
/// A tap opens or closes the group.
struct PipelineGroupTitle: View {
    let group: PipelineGroup
    let count: Int
    let collapsed: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // Only what waits on the user takes the accent.
                    Text(group.title)
                        .font(.headline)
                        .foregroundStyle(group.group == "waiting_for_you" ? Color.accent : Color.primary)
                    Text("\(count)").font(.subheadline).monospacedDigit().foregroundStyle(.secondaryText)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .rotationEffect(.degrees(collapsed ? -90 : 0))
                        .foregroundStyle(.secondaryText)
                }
                if !collapsed, let explainer = group.explainer {
                    Text(explainer)
                        .font(.system(.footnote, design: .serif))
                        .foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.title), \(count) \(count == 1 ? "card" : "cards")")
        .accessibilityHint(group.explainer ?? "")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .accessibilityAddTraits([.isHeader, .isButton])
    }
}

/// A Pipeline row: two lines. The face (a hot lead in a pink ring), the name with Hot and the time; then the status
/// line, or the stage and app when there is none. A date to rate shows the five tiles under it: one tap rates.
struct PipelineRow: View {
    let card: Card
    let open: () -> Void
    let rate: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Avatar(name: card.name, photo: card.leadPhotoUrl, size: 44)
                        .overlay {
                            if card.hot { Circle().strokeBorder(Color.hot, lineWidth: 2).padding(-4) }
                        }
                        .padding(card.hot ? 2 : 0)
                    VStack(alignment: .leading, spacing: 2) {
                        AdaptiveStack {
                            HStack(spacing: 6) {
                                Text(card.name).font(.headline)
                                if card.hot { Badge(.hot) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if let time = card.lastActivity {
                                TimeAgoText(date: time).font(.subheadline).foregroundStyle(.secondaryText)
                            }
                        }
                        PipelineStatus(card: card)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the card")
            if card.reason == "rate_date" {
                // Starts empty each time: a tap saves, and the row leaves Waiting for you.
                RatingRow(rating: Binding(get: { nil }, set: { if let value = $0 { rate(value) } }), compact: true)
                    .padding(.leading, 56)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Rate the date with \(card.name)")
            }
        }
    }
}

/// A Pipeline row's status line, worded by `Card.pipelineStatus`, or the stage and app when it has none. The AI
/// marker shows where the AI made the draft or is acting.
private struct PipelineStatus: View {
    let card: Card

    var body: some View {
        HStack(spacing: 5) {
            if card.autopilotActivity == "planned", let planned = card.plannedSend {
                PlannedRing(draft: planned)
            }
            if let marker { AIMarker(marker) }
            Text(card.pipelineStatus() ?? "\(card.stage.title) · \(card.app.capitalized)")
                .lineLimit(2)
        }
        .font(.subheadline)
        .foregroundStyle(card.pipelineStatus() == nil ? Color.secondaryText : Color.primary.opacity(0.8))
    }

    private var marker: AIMarker.Kind? {
        card.pipelineGroup == "handled_by_autopilot" ? .autopilot : card.reason == "draft_in_review" ? .draft : nil
    }
}

/// How far along a match is, as a track to tap: Matched to Dated. The Add card sheet's stage.
struct StageSteps: View {
    @Binding var stage: Stage

    static let steps: [(Stage, String)] = [
        (.matched, "Matched"), (.chatting, "Chatting"), (.numberSwapped, "Number"), (.dateSet, "Date set"), (.dated, "Dated"),
    ]

    var body: some View {
        let current = Self.steps.firstIndex { $0.0 == stage } ?? 0
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                let passed = index <= current
                let now = index == current
                let grey = Color(uiColor: .systemGray4)
                Button {
                    withAnimation(.snappy) { stage = step.0 }
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            HStack(spacing: 0) {
                                Rectangle().fill(index == 0 ? Color.clear : passed ? Color.primary : grey).frame(height: 2)
                                Rectangle()
                                    .fill(index == Self.steps.count - 1 ? Color.clear : index < current ? Color.primary : grey)
                                    .frame(height: 2)
                            }
                            Circle()
                                .fill(passed ? Color.primary : grey)
                                .frame(width: now ? 14 : 10, height: now ? 14 : 10)
                                .overlay { if now { Circle().stroke(Color.primary.opacity(0.25), lineWidth: 4) } }
                        }
                        .frame(height: 18)
                        Text(step.1)
                            .font(.caption.weight(now ? .bold : .regular))
                            .foregroundStyle(passed ? Color.primary : Color.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(step.0.title)
                .accessibilityAddTraits(now ? .isSelected : [])
            }
        }
        .haptic(.tick, trigger: stage)
    }
}
