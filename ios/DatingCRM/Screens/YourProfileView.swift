import SwiftUI

/// The user's own dating profile, the way a match sees it: the lead photo large, Goodhour's ideas for the profile
/// under it, then the photos in order, the bio and prompt answers accepted for each dating app, and the voice
/// questionnaire. Each part opens its editor (`PhotosView`, `BiosView`, `VoiceView`). You opens it from the profile
/// row at its top.
struct YourProfileView: View {
    let client: APIClient

    @State private var photos: [ProfilePhoto]?
    @State private var lead: UIImage?
    @State private var bios: [String: Bio] = [:]
    @State private var voice: Voice?
    @State private var apps: [ConnectedApp] = []
    @State private var failed = false

    /// The photos in profile order: ranked ones by rank, then the rest as uploaded.
    static func ordered(_ photos: [ProfilePhoto]) -> [ProfilePhoto] {
        photos.enumerated().sorted { a, b in
            switch (a.element.rank, b.element.rank) {
            case let (x?, y?): x < y
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): a.offset < b.offset
            }
        }.map(\.element)
    }

    private var onApps: [String] { YouSummary.datingApps(apps).map(\.app) }

    private var ideas: [ProfileIdea] {
        guard let photos else { return [] }
        return YouSummary.ideas(photos: photos, bios: bios, voice: voice, apps: onApps)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                hero
                if failed && photos == nil {
                    ErrorRow(text: "Your profile did not load. Check your connection, then tap to try again.") { await load() }
                        .padding(.horizontal, Space.l)
                }
                if !ideas.isEmpty { ideasCard }
                if let photos, !photos.isEmpty { photoStrip(Self.ordered(photos)) }
                biosPart
                voicePart
            }
            .padding(.bottom, Space.xxl)
        }
        .navigationTitle("Your profile")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        // Again on every return from an editor, so the change shows.
        .task { await load() }
    }

    // MARK: Parts

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let lead {
                    Image(uiImage: lead).resizable().scaledToFill()
                } else if photos == nil && !failed {
                    Rectangle().fill(.skeleton).skeleton()
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: 96))
                        .foregroundStyle(Color.accent.opacity(0.5))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.accentSoft)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 420)
            .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 4) {
                Text(lead == nil ? "Add your lead photo" : "Your lead photo")
                    .font(.pageTitle)
                Text("As your matches see you")
                    .font(.subheadline)
                    .opacity(0.85)
                if !onApps.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(YouSummary.datingApps(apps)) { app in
                            HStack(spacing: 5) { AppDot(state: app.state); Text(app.app.capitalized) }
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .foregroundStyle(.white)
            .padding(Space.l)
        }
        .clipShape(.rect(cornerRadius: 28))
        .padding(.horizontal, Space.m)
        .overlay {
            NavigationLink { PhotosView(client: client) } label: { Color.clear }
                .accessibilityLabel("Photos")
        }
    }

    private var ideasCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Goodhour has \(ideas.count) idea\(ideas.count == 1 ? "" : "s")")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondaryText)
                .padding(.bottom, Space.xs)
            ForEach(ideas) { idea in
                NavigationLink { editor(idea.target) } label: {
                    HStack(spacing: Space.m) {
                        SettingsIcon(symbol: symbol(idea.target))
                        Text(idea.text).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondaryText)
                    }
                    .padding(.vertical, Space.m)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if idea != ideas.last { Divider().padding(.leading, 42) }
            }
        }
        .padding(Space.l)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 24))
        .padding(.horizontal, Space.m)
    }

    private func photoStrip(_ photos: [ProfilePhoto]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            partHeader("Photos") { PhotosView(client: client) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.s) {
                    ForEach(photos) { photo in
                        PhotoThumb(client: client, photo: photo)
                    }
                }
                .padding(.horizontal, Space.l)
            }
        }
    }

    @ViewBuilder private var biosPart: some View {
        let filled = BiosView.apps.filter { app in
            guard let bio = bios[app] else { return false }
            return !bio.bio.isEmpty || !bio.prompts.isEmpty
        }
        VStack(alignment: .leading, spacing: Space.s) {
            partHeader("Bios and prompts") { BiosView(client: client) }
            if filled.isEmpty {
                card {
                    Text("No bio yet. Type yours as it is on the app and Goodhour rewrites it in your voice.")
                        .font(.lede)
                        .foregroundStyle(.secondaryText)
                }
            }
            ForEach(filled, id: \.self) { app in
                let bio = bios[app] ?? Bio()
                if !bio.bio.isEmpty {
                    card {
                        Text("On \(app.capitalized)").font(.footnote.weight(.semibold)).foregroundStyle(.secondaryText)
                        Text(bio.bio).font(.lede)
                    }
                }
                ForEach(bio.prompts.keys.sorted(), id: \.self) { prompt in
                    card {
                        Text(prompt.uppercased()).font(.footnote.weight(.semibold)).foregroundStyle(.secondaryText)
                        Text(bio.prompts[prompt] ?? "").font(.system(.title3, design: .serif, weight: .semibold))
                    }
                }
            }
        }
    }

    @ViewBuilder private var voicePart: some View {
        if let voice {
            let answered = voice.answers.values.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
            VStack(alignment: .leading, spacing: Space.s) {
                partHeader("Voice") { VoiceView(client: client) }
                card {
                    Text("\(answered) of \(voice.questions.count) questions answered")
                        .font(.headline)
                    Text("Drafts and rewrites are written in your style, learned from these answers and your chats.")
                        .font(.lede)
                        .foregroundStyle(.secondaryText)
                }
            }
        }
    }

    // MARK: Pieces

    private func partHeader<Editor: View>(_ title: String, @ViewBuilder editor: @escaping () -> Editor) -> some View {
        HStack {
            Text(title).font(.title3.bold())
            Spacer()
            NavigationLink("Edit") { editor() }
                .font(.body.weight(.semibold))
                .accessibilityLabel("Edit \(title.lowercased())")
        }
        .padding(.horizontal, Space.l)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.l)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 22))
            .padding(.horizontal, Space.m)
    }

    @ViewBuilder private func editor(_ target: ProfileIdea.Target) -> some View {
        switch target {
        case .photos: PhotosView(client: client)
        case .bios: BiosView(client: client)
        case .voice: VoiceView(client: client)
        }
    }

    private func symbol(_ target: ProfileIdea.Target) -> String {
        switch target {
        case .photos: "photo"
        case .bios: "text.alignleft"
        case .voice: "waveform"
        }
    }

    private func load() async {
        // A reload keeps what is on screen; only a first load that fails shows the error.
        let loaded = try? await client.photos()
        failed = loaded == nil
        photos = loaded ?? photos
        voice = (try? await client.voice()) ?? voice
        apps = (try? await client.connectedApps()) ?? apps
        for app in BiosView.apps {
            if let bio = try? await client.bio(app: app) { bios[app] = bio }
        }
        if let first = Self.ordered(loaded ?? []).first {
            lead = (try? await client.photoImage(id: first.id)).flatMap(UIImage.init(data:)) ?? lead
        } else if loaded != nil {
            lead = nil
        }
    }
}

/// One photo in the profile's strip, with its place on the profile. A skeleton while it loads.
private struct PhotoThumb: View {
    let client: APIClient
    let photo: ProfilePhoto
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(.skeleton).skeleton()
            }
            if let rank = photo.rank {
                Text("\(rank)")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(.black.opacity(0.55), in: .circle)
                    .padding(6)
            }
        }
        .frame(width: 96, height: 128)
        .clipShape(.rect(cornerRadius: 14))
        .overlay(alignment: .bottom) {
            if photo.suggestedEdit != nil {
                Text("Edit ready")
                    .font(.caption2.bold())
                    .foregroundStyle(.accent)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.accentSoft, in: .capsule)
                    .padding(6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(photo.rank.map { "Photo \($0)" } ?? "Photo")
        .task(id: photo.id) {
            image = (try? await client.photoImage(id: photo.id)).flatMap(UIImage.init(data:))
        }
    }
}
