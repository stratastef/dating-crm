import SwiftUI

/// Goodhour sorts (the sorted grid, ADR 0004): the batch already sorted into Goodhour's likes, as a grid of ticked
/// faces, its passes, and the few it is not sure about. Tap a face to untick it, tap a pass to like them instead,
/// answer the "not sure" ones in a deck, and hold the button to send everything ticked or answered at once. A long
/// press on a face opens the full profile; "Swipe through" checks the likes as a deck. Nothing is sent before the
/// hold, and the unanswered "not sure" ones keep waiting.
struct SwipeSorted: View {
    let candidates: [SwipeCandidate]
    let open: (SwipeCandidate) -> Void
    let send: ([(candidate: SwipeCandidate, swipe: Swipe)]) -> Void

    /// The user's own answers, by candidate: an untick, a rescued pass, an answered "not sure".
    @State private var choices: [Int: Swipe] = [:]
    /// Which deck is open to check: Goodhour's likes or the "not sure" ones.
    @State private var checking: Check?
    @State private var haptic: Haptic?

    /// A deck to check, with its people fixed as it opens: answering takes no one out from under it.
    private struct Check: Identifiable {
        let id = UUID()
        let title: String
        let people: [SwipeCandidate]
    }

    private var likes: [SwipeCandidate] { candidates.filter { $0.suggestion == .like } }
    private var passes: [SwipeCandidate] { candidates.filter { $0.suggestion == .pass } }
    private var unsure: [SwipeCandidate] { candidates.filter { $0.suggestion == .unsure } }

    /// The swipe a candidate gets on send: the user's answer, else Goodhour's call. Nil for an unanswered "not sure".
    private func choice(_ candidate: SwipeCandidate) -> Swipe? {
        choices[candidate.id] ?? candidate.suggestion.swipe
    }

    private var outgoing: [(candidate: SwipeCandidate, swipe: Swipe)] {
        candidates.compactMap { candidate in choice(candidate).map { (candidate: candidate, swipe: $0) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                lead
                if !likes.isEmpty { likesGrid }
                if !unsure.isEmpty { unsureRows }
                if !passes.isEmpty { passRows }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .safeAreaBar(edge: .bottom) {
            if !outgoing.isEmpty {
                HoldToSend(title: Self.sendTitle(outgoing)) {
                    let sent = outgoing
                    choices = [:]
                    send(sent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .sheet(item: $checking) { check in
            CheckDeck(title: check.title, people: check.people) { candidate, swipe in
                choices[candidate.id] = swipe
            }
        }
        .haptic(haptic)
    }

    private var lead: some View {
        let count = candidates.count
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(count) new \(count == 1 ? "profile" : "profiles").")
                .font(.title2.weight(.semibold))
            Text(Self.leadLine(likes: likes.count, passes: passes.count, unsure: unsure.count))
                .foregroundStyle(.secondaryText)
        }
        .fontDesign(.serif)
    }

    static func leadLine(likes: Int, passes: Int, unsure: Int) -> String {
        var parts: [String] = []
        if likes > 0 { parts.append("I'd like \(likes)") }
        if passes > 0 { parts.append("pass on \(passes)") }
        var line = parts.joined(separator: " and ")
        if unsure > 0 { line += line.isEmpty ? "I need you on \(unsure)" : ", and I need you on \(unsure)" }
        return line.prefix(1).uppercased() + line.dropFirst() + "."
    }

    static func sendTitle(_ outgoing: [(candidate: SwipeCandidate, swipe: Swipe)]) -> String {
        let likes = outgoing.filter { $0.swipe == .like }.count, passes = outgoing.count - likes
        let parts = [likes > 0 ? "\(likes) \(likes == 1 ? "like" : "likes")" : nil,
                     passes > 0 ? "\(passes) \(passes == 1 ? "pass" : "passes")" : nil].compactMap(\.self)
        return "Hold to send " + parts.joined(separator: ", ")
    }

    // MARK: Likes

    private var likesGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Likes", systemImage: "heart.fill").font(.headline)
                Text("\(likes.filter { choice($0) == .like }.count) of \(likes.count)")
                    .foregroundStyle(.secondaryText)
                Spacer()
                Button("Swipe through", systemImage: "rectangle.stack") {
                    checking = Check(title: "Goodhour's likes", people: likes)
                }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.glass)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(likes) { candidate in
                    tile(candidate)
                }
            }
            .tourSpotlight(.swipe)
            Text("Tap a face to untick it. Hold one to see the whole profile.")
                .font(.footnote)
                .fontDesign(.serif)
                .foregroundStyle(.secondaryText)
        }
    }

    private func tile(_ candidate: SwipeCandidate) -> some View {
        let on = choice(candidate) == .like
        return Color.clear
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                FramedPhoto(url: candidate.stills.first, window: 1000) {
                    Color(uiColor: .secondarySystemBackground)
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(candidate.paidItem == nil ? candidate.name : "\(candidate.name) ★")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.8), radius: 3)
                    .lineLimit(1)
                    .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: on ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.body)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(on ? Color.black : Color.white, on ? Color.white : Color.black.opacity(0.6))
                    .padding(5)
                    .contentTransition(.symbolEffect(.replace))
            }
            .clipShape(.rect(cornerRadius: 14))
            .opacity(on ? 1 : 0.4)
            .contentShape(.rect(cornerRadius: 14))
            .onTapGesture { toggle(candidate, from: .like) }
            .onLongPressGesture(minimumDuration: 0.4) { open(candidate) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(candidate.nameAndAge)
            .accessibilityValue(on ? "Will be liked" : "Will be passed")
            .accessibilityHint("Toggles the like.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle(candidate, from: .like) }
            .accessibilityAction(named: "Open profile") { open(candidate) }
    }

    /// Flips a candidate between like and pass, away from Goodhour's call `from` and back.
    private func toggle(_ candidate: SwipeCandidate, from call: Swipe) {
        haptic = Haptic(.tick)
        let current = choice(candidate) ?? call
        let flipped: Swipe = current == .like ? .pass : .like
        withAnimation(.snappy) { choices[candidate.id] = flipped == call ? nil : flipped }
    }

    // MARK: Not sure

    private var unsureRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Not sure", systemImage: "questionmark.circle").font(.headline)
                Text("\(unsure.count)").foregroundStyle(.secondaryText)
                Spacer()
                if unsure.contains(where: { choices[$0.id] == nil }) {
                    Button("Answer") { checkUnsure() }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.glass)
                }
            }
            ForEach(unsure) { candidate in
                Button {
                    if choices[candidate.id] == nil { checkUnsure() } else { open(candidate) }
                } label: {
                    row(candidate, detail: candidate.question ?? candidate.reason, answer: choices[candidate.id])
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func checkUnsure() {
        checking = Check(title: "Not sure", people: unsure.filter { choices[$0.id] == nil })
    }

    // MARK: Passes

    private var passRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Passes", systemImage: "xmark").font(.headline)
                Text("\(passes.count)").foregroundStyle(.secondaryText)
            }
            ForEach(passes) { candidate in
                Button {
                    toggle(candidate, from: .pass)
                } label: {
                    row(candidate, detail: candidate.reason, answer: choices[candidate.id])
                }
                .buttonStyle(.plain)
                .accessibilityHint("Toggles between pass and like.")
            }
        }
    }

    /// A face, the name, one line, and what the user chose when it differs from Goodhour's call.
    private func row(_ candidate: SwipeCandidate, detail: String, answer: Swipe?) -> some View {
        HStack(spacing: 12) {
            Avatar(name: candidate.name, photo: candidate.stills.first, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.nameAndAge).font(.headline)
                Text(detail).font(.subheadline).fontDesign(.serif).foregroundStyle(.secondaryText).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let answer {
                Label(answer.title, systemImage: answer == .like ? "heart.fill" : "xmark")
                    .font(.subheadline.weight(.semibold))
                    .labelStyle(.titleAndIcon)
            } else {
                Image(systemName: "chevron.right").foregroundStyle(.secondaryText)
            }
        }
        .padding(10)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 18))
        .contentShape(.rect(cornerRadius: 18))
    }
}

/// The sorted grid's deck: Goodhour's likes, or the "not sure" ones, one card at a time. A swipe only records the
/// answer; the hold on the grid sends.
private struct CheckDeck: View {
    let title: String
    let people: [SwipeCandidate]
    let choose: (SwipeCandidate, Swipe) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var index = 0

    var body: some View {
        NavigationStack {
            Group {
                if index < people.count {
                    SwipeDeck(
                        cards: Array(people[index...].prefix(2)), showsLanes: true,
                        decide: { candidate, swipe in
                            choose(candidate, swipe)
                            index += 1
                        })
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                } else {
                    ContentUnavailableView {
                        Label("All checked", systemImage: "checkmark.circle")
                    } description: {
                        Text("Hold the button on the grid to send.").foregroundStyle(.secondaryText)
                    } actions: {
                        Button("Done") { dismiss() }.buttonStyle(.primaryCapsule)
                    }
                    .fontDesign(.serif)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .haptic(.done, trigger: index) { _, new in new >= people.count }
        }
    }
}

/// Send by holding: a fill sweeps across the button with rising taps, and letting go early takes it back and says
/// to keep holding. VoiceOver sends with a plain activate, as holding is hard there.
struct HoldToSend: View {
    let title: String
    let send: () -> Void

    @State private var progress = 0.0
    @State private var holding = false
    @State private var hint = false
    @State private var haptic: Haptic?

    private static let duration = 0.9

    var body: some View {
        Text(hint && !holding ? "Keep holding to send" : title)
            .font(.headline)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Color.primary
                        Color.secondaryText.frame(width: geometry.size.width * progress)
                    }
                }
            }
            .clipShape(.capsule)
            .contentShape(.capsule)
            .onLongPressGesture(minimumDuration: Self.duration) {
                holding = false
                progress = 0
                send()
            } onPressingChanged: { pressing in
                holding = pressing
                if pressing {
                    withAnimation(.linear(duration: Self.duration)) { progress = 1 }
                    rampUp()
                } else if progress < 1 {
                    hint = true
                    withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
                }
            }
            .haptic(haptic)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title.replacingOccurrences(of: "Hold to send", with: "Send"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { send() }
    }

    /// Taps that come faster as the fill grows, while the finger stays down.
    private func rampUp() {
        Task {
            for gap in [220, 180, 150, 120, 100] {
                try? await Task.sleep(for: .milliseconds(gap))
                guard holding else { return }
                haptic = Haptic(.count)
            }
        }
    }
}
