import AVFoundation
import SwiftUI

/// A match's full profile, as one long scroll the way the dating apps lay it out: the name, then photos and
/// prompts taking turns with the facts as chips, then what Goodhour thinks (its suggestion and the match read).
/// Photos are never cropped: each shows whole, full width at its own aspect ratio. One view for Review, Swipe and
/// the chat; only the bar at the bottom changes (`Actions`). In the chat it is a page beside the thread (`inline`),
/// so it brings no navigation bar or Close of its own.
struct MatchProfileView: View {
    /// What the bar at the bottom offers.
    enum Actions {
        /// None: opened from the chat.
        case none
        /// Pass and Like, the suggested one filled (Swipe). Each closes the profile first.
        case swipe(suggested: Swipe?, answer: (Swipe) -> Void)
        /// Open the chat (Review). As a sheet it closes the profile first; inline, the chat goes on top of it.
        case reply(() -> Void)
    }

    let client: APIClient
    let person: Person
    var actions: Actions = .none
    var inline = false

    @Environment(\.dismiss) private var dismiss
    @State private var read: [Inference] = []
    /// The photo being pinched: drawn above the rest of the page while it is zoomed.
    @State private var zoomed: URL?

    var body: some View {
        Group {
            if inline {
                page
            } else {
                NavigationStack {
                    page.toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", systemImage: "xmark") { dismiss() }
                        }
                    }
                }
            }
        }
        .task { await loadRead() }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                ForEach(blocks) { block in
                    switch block.content {
                    case .photo(let url) where url.isVideo: ProfileVideo(url: url)
                    case .photo(let url):
                        MatchPhoto(name: person.name, url: url) { zoomed = $0 ? url : nil }
                            .zIndex(zoomed == url ? 1 : 0)
                    case .prompt(let prompt): PromptCard(question: prompt.question, answer: prompt.answer)
                    case .bio(let bio): PromptCard(question: "About me", answer: bio)
                    case .facts(let facts): FactChips(facts: facts)
                    }
                }
                goodhour
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDisabled(zoomed != nil)  // two fingers on a photo zoom it, they don't scroll the page
        .safeAreaBar(edge: .bottom) { bar }
        // A hard edge: with the soft one the last lines read through the Pass and Like buttons.
        .scrollEdgeEffectStyle(.hard, for: .bottom)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(person.nameAndAge)
                .font(.largeTitle.bold())
            if !person.subtitle.isEmpty {
                Text(person.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .padding(.top, 4)
    }

    /// The page, in the dating apps' rhythm: a photo, then a prompt (or the bio), the facts after the first one, and
    /// so on; what is left of either runs on at the end.
    private var blocks: [Block] {
        var photos = person.photos[...]
        var words: [Block.Content] = []
        if !person.bio.isEmpty { words.append(.bio(person.bio)) }
        words += person.prompts.map { Block.Content.prompt($0) }
        var texts = words[...]
        var page: [Block.Content] = []
        var factsShown = person.facts.isEmpty
        while !photos.isEmpty || !texts.isEmpty {
            if let photo = photos.popFirst() { page.append(.photo(photo)) }
            if let text = texts.popFirst() { page.append(text) }
            if !factsShown {
                page.append(.facts(person.facts))
                factsShown = true
            }
        }
        if !factsShown { page.append(.facts(person.facts)) }
        return page.enumerated().map { Block(id: $0.offset, content: $0.element) }
    }

    /// Goodhour's suggestion (Swipe) and the match read (a card), under the AI marker.
    @ViewBuilder private var goodhour: some View {
        if person.suggestion != nil || !read.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if let suggestion = person.suggestion {
                    AIMarker(.suggests)
                    Text("\(Text(suggestion.title).bold()). \(suggestion.reason)")
                }
                if !read.isEmpty {
                    Text("Goodhour's read").font(.headline)
                    ForEach(read) { inference in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(inference.title).font(.subheadline.weight(.semibold))
                                Text(inference.text)
                            }
                            Spacer(minLength: 8)
                            Text(inference.corrected == nil ? inference.confidenceWord : "Corrected by you")
                                .font(.footnote)
                                .foregroundStyle(.secondaryText)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 22))
            .padding(.top, 6)
        }
    }

    @ViewBuilder private var bar: some View {
        switch actions {
        case .none:
            EmptyView()
        case .swipe(let suggested, let answer):
            HStack(spacing: 8) {
                ForEach([Swipe.pass, .like], id: \.self) { swipe in
                    let label = Label(swipe.title, systemImage: swipe == .like ? "heart.fill" : "xmark")
                    let tap = {
                        dismiss()
                        answer(swipe)
                    }
                    if swipe == suggested {
                        Button(action: tap) { label }.buttonStyle(.primaryCapsule)
                    } else {
                        Button(action: tap) { label }.buttonStyle(.secondaryCapsule)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        case .reply(let open):
            Button("Open chat", systemImage: "bubble.left") {
                if !inline { dismiss() }  // inline, it is a page the chat goes on top of
                open()
            }
            .buttonStyle(.primaryCapsule)
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
    }

    private func loadRead() async {
        guard let cardID = person.cardID else { return }
        // The read is extra: the profile reads fine without it, so a failure shows nothing.
        read = (try? await client.read(cardID: cardID)) ?? []
    }
}

extension MatchProfileView {
    /// Who the profile shows: a card's match or a swipe candidate.
    struct Person {
        var name: String
        var age: Int?
        /// "3 mi · Product designer at Acme · Brooklyn · Hinge".
        var subtitle: String
        var photos: [URL]
        var bio: String
        var prompts: [MatchProfile.Prompt]
        /// What the chips show: where they live, work and studied, then the app's own facts.
        var facts: [String]
        var suggestion: (title: String, reason: String)?
        /// For the match read; nil for a swipe candidate.
        var cardID: Int?

        var nameAndAge: String { age.map { "\(name), \($0)" } ?? name }

        init(card: Card) {
            let profile = card.profile ?? MatchProfile()
            name = card.name
            age = profile.age
            subtitle = Self.subtitle(distanceMi: profile.distanceMi, job: profile.job, app: card.app)
            photos = card.photos ?? card.leadPhotoUrl.map { [$0] } ?? []
            bio = profile.bio ?? ""
            prompts = profile.prompts ?? []
            facts = [profile.city, profile.school].compactMap(\.self) + (profile.facts ?? [])
            cardID = card.id
        }

        init(candidate: SwipeCandidate) {
            let profile = candidate.profile ?? MatchProfile()
            name = candidate.name
            age = candidate.age
            subtitle = Self.subtitle(distanceMi: candidate.distanceMi, job: profile.job, app: candidate.app)
            photos = candidate.photos
            bio = candidate.bio
            prompts = profile.prompts ?? []
            facts = [profile.city, profile.school].compactMap(\.self) + (profile.facts ?? [])
            suggestion = (candidate.suggestion.title, [candidate.reason, candidate.question].compactMap(\.self).joined(separator: " "))
        }

        private static func subtitle(distanceMi: Int?, job: String?, app: String) -> String {
            let distance = distanceMi.map {
                Measurement(value: Double($0), unit: UnitLength.miles).formatted(.measurement(width: .abbreviated, usage: .road))
            }
            return [distance, job, app.capitalized].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    private struct Block: Identifiable {
        enum Content {
            case photo(URL), prompt(MatchProfile.Prompt), bio(String), facts([String])
        }

        let id: Int
        let content: Content
    }
}

/// One photo, whole: full width at its own aspect ratio, never cropped. 4:5 (the dating apps' usual shape) while it
/// loads. A tap shows it full screen.
private struct MatchPhoto: View {
    let name: String
    let url: URL
    /// True while the user pinches it, false once it is back in place.
    let zooming: (Bool) -> Void

    var body: some View {
        CachedAsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFit().blurredFace()
                    .accessibilityLabel("Photo of \(name)")
                    .clipShape(.rect(cornerRadius: 22))
                    .pinchToZoom(zooming)
            case .failure:
                placeholder.overlay { Image(systemName: "photo").foregroundStyle(.secondaryText) }
                    .clipShape(.rect(cornerRadius: 22))
            default:
                placeholder.clipShape(.rect(cornerRadius: 22))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var placeholder: some View {
        Color(uiColor: .secondarySystemBackground)
            .aspectRatio(4 / 5, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// A profile video, as the dating apps play one: whole at its own aspect ratio, looping and muted until the user
/// taps the speaker. It plays while on screen.
private struct ProfileVideo: View {
    let url: URL

    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    /// Width over height; portrait 9:16 until the video says.
    @State private var ratio: CGFloat = 9 / 16
    @State private var muted = true

    var body: some View {
        PlayerLayerView(player: player)
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: .secondarySystemBackground))
            .clipShape(.rect(cornerRadius: 22))
            .overlay(alignment: .bottomTrailing) {
                Button(muted ? "Unmute" : "Mute", systemImage: muted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                    muted.toggle()
                    player?.isMuted = muted
                }
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
                .padding(10)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Profile video")
            .task { await start() }
            .onDisappear { player?.pause() }
    }

    private func start() async {
        if let player {
            player.play()
            return
        }
        let asset = AVURLAsset(url: url)
        let queue = AVQueuePlayer()
        queue.isMuted = muted
        looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(asset: asset))
        player = queue
        queue.play()
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else { return }
        let shown = size.applying(transform)
        if shown.height != 0 { ratio = abs(shown.width / shown.height) }
    }
}

/// An `AVPlayerLayer` that fits the video, without the system player's controls.
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?

    func makeUIView(context: Context) -> PlayerView { PlayerView() }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.player = player
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }

        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            playerLayer.videoGravity = .resizeAspect
        }

        required init?(coder: NSCoder) {
            fatalError("not used from a storyboard")
        }
    }
}

/// A prompt as the dating apps show one: the question small, the answer large in New York.
private struct PromptCard: View {
    let question: String
    let answer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondaryText)
            Text(answer)
                .font(.title2)
                .fontDesign(.serif)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

/// The facts as chips that wrap onto as many lines as they need.
private struct FactChips: View {
    let facts: [String]

    var body: some View {
        FlowLayout(spacing: 7) {
            ForEach(facts, id: \.self) { fact in
                Text(fact)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color(uiColor: .secondarySystemBackground), in: .capsule)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lays its views out left to right, wrapping onto a new line when the next one does not fit. A view wider than the
/// whole line (a long chip at the largest text sizes) gets the line's width and wraps its own text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    private func size(_ subview: LayoutSubview, width: CGFloat) -> CGSize {
        let natural = subview.sizeThatFits(.unspecified)
        guard natural.width > width, width.isFinite else { return natural }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = size(subviews[index], width: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = size(subviews[index], width: width)
            if !row.indices.isEmpty && row.width + spacing + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// Pinch to zoom in place, as Instagram does: the photo grows from between the fingers, over the rest of the page,
/// and springs back into its place when they let go. Nothing opens.
private struct PinchToZoom: ViewModifier {
    let zooming: (Bool) -> Void

    @State private var scale: CGFloat = 1
    /// Where the fingers first met the photo: it grows from there.
    @State private var anchor: UnitPoint = .center
    @GestureState private var pinching = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: anchor)
            .gesture(
                MagnifyGesture()
                    .updating($pinching) { _, state, _ in state = true }
                    .onChanged { value in
                        if scale == 1 { anchor = value.startAnchor }
                        scale = min(max(1, value.magnification), 4)
                    }
            )
            // Ended or cancelled, the photo springs back; the page draws it on top until it has landed.
            .onChange(of: pinching) { _, now in
                if now {
                    zooming(true)
                } else {
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                        scale = 1
                    } completion: {
                        zooming(false)
                    }
                }
            }
            .accessibilityHint("Pinch to zoom")
    }
}

private extension View {
    func pinchToZoom(_ zooming: @escaping (Bool) -> Void) -> some View {
        modifier(PinchToZoom(zooming: zooming))
    }
}
