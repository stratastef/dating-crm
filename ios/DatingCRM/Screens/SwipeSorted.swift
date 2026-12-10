import SwiftUI

/// Goodhour sorts (the sorted grid, ADR 0004, hybrid H2): the batch already sorted into Goodhour's likes, as a grid
/// of ticked faces, the few it is not sure about, and its passes. Tapping a face opens the likes as a deck from that
/// face, to swipe through and check; "Swipe through" opens it from the first. A long press on a face opens the full
/// profile. Tapping a "not sure" row opens those as a deck from that person; tapping a pass likes them instead. Hold
/// the button to send everything at once. Nothing is sent before the hold, and unanswered "not sure" ones wait.
struct SwipeSorted: View {
    let candidates: [SwipeCandidate]
    let open: (SwipeCandidate) -> Void
    let send: ([(candidate: SwipeCandidate, swipe: Swipe)]) -> Void
    /// "13 likes and 5 passes sent." after a send that left "not sure" ones waiting. Nil before any send.
    var sentLine: String?

    /// The user's own answers, by candidate, kept only where they differ from Goodhour's call.
    @State private var choices: [Int: Swipe] = [:]
    /// The deck open to check, with its people fixed as it opens.
    @State private var checking: Check?
    @State private var haptic: Haptic?

    private struct Check: Identifiable {
        let id = UUID()
        let title: String
        let people: [SwipeCandidate]
    }

    private var likes: [SwipeCandidate] { candidates.filter { $0.suggestion == .like } }
    private var passes: [SwipeCandidate] { candidates.filter { $0.suggestion == .pass } }
    /// The Passes rows: Goodhour's passes, then the likes the user turned into passes.
    private var passRowsPeople: [SwipeCandidate] {
        passes + likes.filter { choices[$0.id] == .pass }
    }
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
            VStack(alignment: .leading, spacing: 24) {
                lead
                if !likes.isEmpty { likesGrid }
                if !unsure.isEmpty { unsureRows }
                if !passRowsPeople.isEmpty { passRows }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        // Rows fade out under the title instead of being cut off.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Color.black
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .safeAreaBar(edge: .bottom) {
            if !outgoing.isEmpty {
                HoldToSend(title: Self.sendTitle(outgoing)) {
                    send(outgoing)
                    choices = [:]
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .sheet(item: $checking) { check in
            CheckDeck(title: check.title, people: check.people) { candidate, swipe in
                choices[candidate.id] = swipe == candidate.suggestion.swipe ? nil : swipe
            }
        }
        .haptic(haptic)
    }

    /// One serif sentence: the count, then Goodhour's split in a quieter voice.
    private var lead: some View {
        let count = candidates.count
        let waiting = unsure.count(where: { choices[$0.id] == nil })
        if let sentLine, likes.isEmpty, passes.isEmpty {
            return (Text("\(sentLine) ").font(.system(size: 22, weight: .semibold, design: .serif))
                + Text(waiting == 0 ? "Hold to send your answers."
                    : "\(waiting) still \(waiting == 1 ? "needs" : "need") you.")
                .font(.system(size: 16, design: .serif))
                .foregroundStyle(.secondaryText))
                .fixedSize(horizontal: false, vertical: true)
        }
        return (Text("\(count) new \(count == 1 ? "profile" : "profiles"). ")
            .font(.system(size: 22, weight: .semibold, design: .serif))
            + Text(Self.leadLine(likes: likes.count, passes: passes.count, unsure: unsure.count))
            .font(.system(size: 16, design: .serif))
            .foregroundStyle(.secondaryText))
            .fixedSize(horizontal: false, vertical: true)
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
        return "Hold to send " + parts.joined(separator: " and ")
    }

    // MARK: Likes

    private var likesGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
                Text("Likes").font(.headline)
                Text("\(likes.filter { choice($0) == .like }.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondaryText)
                Spacer()
                Button {
                    checking = Check(title: "Goodhour's likes", people: likes)
                } label: {
                    Label("Swipe through", systemImage: "square.stack.3d.up")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(Array(likes.enumerated()), id: \.element.id) { index, candidate in
                    tile(candidate, at: index)
                }
            }
            .tourSpotlight(.swipe)
            Text("Tap a face to swipe from there. Hold one to see the whole profile.")
                .font(.footnote)
                .fontDesign(.serif)
                .foregroundStyle(.secondaryText)
        }
    }

    private func tile(_ candidate: SwipeCandidate, at index: Int) -> some View {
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
                Image(systemName: on ? "checkmark" : "xmark")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(.black)
                    .frame(width: 20, height: 20)
                    .background(.white, in: .circle)
                    .padding(5)
                    .contentTransition(.symbolEffect(.replace))
            }
            .clipShape(.rect(cornerRadius: 14))
            .opacity(on ? 1 : 0.35)
            .contentShape(.rect(cornerRadius: 14))
            .onTapGesture {
                haptic = Haptic(.tick)
                checking = Check(title: "Goodhour's likes", people: Array(likes[index...]))
            }
            .onLongPressGesture(minimumDuration: 0.4) { open(candidate) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(candidate.nameAndAge)
            .accessibilityValue(on ? "Will be liked" : "Will be passed")
            .accessibilityHint("Swipes through the likes from here.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: on ? "Pass instead" : "Like") { flip(candidate) }
            .accessibilityAction(named: "Open profile") { open(candidate) }
    }

    /// Flips a candidate between like and pass, away from Goodhour's call and back.
    private func flip(_ candidate: SwipeCandidate) {
        haptic = Haptic(.tick)
        let current = choice(candidate) ?? .pass
        let flipped: Swipe = current == .like ? .pass : .like
        withAnimation(.snappy) { choices[candidate.id] = flipped == candidate.suggestion.swipe ? nil : flipped }
    }

    // MARK: Not sure

    private var unsureRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.circle.fill").foregroundStyle(Color.unsure)
                Text("Not sure").font(.headline)
                Text("\(unsure.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondaryText)
            }
            ForEach(Array(unsure.enumerated()), id: \.element.id) { index, candidate in
                Button {
                    haptic = Haptic(.tick)
                    let rotated = Array(unsure[index...]) + Array(unsure[..<index])
                    checking = Check(title: "Not sure", people: rotated)
                } label: {
                    row(candidate, detail: candidate.question ?? candidate.reason, answer: choices[candidate.id],
                        dashed: true)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Answers from here.")
            }
        }
    }

    // MARK: Passes

    private var passRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "xmark").foregroundStyle(.secondaryText)
                Text("Passes").font(.headline)
                Text("\(passRowsPeople.count(where: { choice($0) == .pass }))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondaryText)
                    .contentTransition(.numericText())
            }
            ForEach(passRowsPeople) { candidate in
                Button {
                    flip(candidate)
                } label: {
                    row(candidate, detail: candidate.reason,
                        answer: candidate.suggestion == .like ? nil : choices[candidate.id], dashed: false)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Likes them instead.")
            }
            Text("Tap to like instead.")
                .font(.footnote)
                .fontDesign(.serif)
                .foregroundStyle(.secondaryText)
        }
    }

    /// A tall photo, the name, one serif line, and the user's answer when they gave one.
    private func row(_ candidate: SwipeCandidate, detail: String, answer: Swipe?, dashed: Bool) -> some View {
        HStack(spacing: 12) {
            FramedPhoto(url: candidate.stills.first, window: 300) {
                Color(uiColor: .tertiarySystemBackground)
            }
            .frame(width: 46, height: 58)
            .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.nameAndAge).font(.headline)
                Text(detail).font(.subheadline).fontDesign(.serif).foregroundStyle(.secondaryText).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let answer {
                Label(answer.title, systemImage: answer == .like ? "heart.fill" : "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(answer == .like ? Color.pink : Color.secondaryText)
            } else {
                Image(systemName: dashed ? "chevron.right" : "heart").foregroundStyle(.secondaryText)
            }
        }
        .padding(10)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 18))
        .overlay {
            if dashed && answer == nil {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(Color.unsure.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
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
                    SwipeDeck(cards: Array(people[index...].prefix(2))) { candidate, swipe in
                        choose(candidate, swipe)
                        index += 1
                    }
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
                // The title and position in a fixed centre slot: a changing inline title jumped sideways.
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(title).font(.headline)
                        if index < people.count {
                            Text("\(index + 1) of \(people.count)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondaryText)
                        }
                    }
                }
                if index < people.count {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .haptic(.done, trigger: index) { _, new in new >= people.count }
        }
    }
}

/// Send by holding: Goodhour's ring fills beside the title with rising taps, and letting go early takes it back and
/// says to keep holding. VoiceOver sends with a plain activate, as holding is hard there.
struct HoldToSend: View {
    let title: String
    let send: () -> Void

    @State private var progress = 0.0
    @State private var holding = false
    @State private var hint = false
    /// The hold reached the end and sent: letting go then is not an early release.
    @State private var completed = false
    @State private var haptic: Haptic?

    private static let duration = 0.9

    var body: some View {
        HStack(spacing: 10) {
            // Only while holding: at rest a near-empty ring reads as a stray dot.
            HourMark(ring: progress, dot: progress >= 1 ? 1 : 0)
                .frame(width: 22, height: 22)
                .opacity(holding ? 1 : 0)
                .environment(\.colorScheme, .light)
            Text(hint && !holding ? "Keep holding to send" : title)
                .font(.headline)
                // The count changes in one frame: an animated change blurred the label.
                .transaction { $0.animation = nil }
        }
        .foregroundStyle(.black)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Color.white
                    Color.swipeGlow.frame(width: geometry.size.width * progress)
                }
            }
        }
        .clipShape(.capsule)
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .contentShape(.capsule)
        .onLongPressGesture(minimumDuration: Self.duration) {
            completed = true
            holding = false
            haptic = Haptic(.thud)
            progress = 0
            send()
        } onPressingChanged: { pressing in
            holding = pressing
            if pressing {
                completed = false
                withAnimation(.linear(duration: Self.duration)) { progress = 1 }
                rampUp()
            } else if !completed {
                // Not `progress < 1`: progress is already 1, the target of the fill, from the first moment.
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

    /// Taps that come faster as the ring fills, while the finger stays down.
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
