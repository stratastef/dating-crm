import UIKit

/// What the Review, Pipeline, Swipe and You tabs show, kept by `MainTabView` for as long as the user is signed in.
/// Once Today has loaded, `prefetch()` fills it in the background, so the first visit to each tab shows its content
/// at once instead of a skeleton. Each tab still reloads on every visit, quietly: a reload replaces what shows in one
/// step, and a failed or cancelled one (the user switched tabs mid-load) keeps it.
@Observable final class TabCache {
    let review: ReviewQueue
    /// `GET /pipeline`, nil until the first load.
    var pipeline: [PipelineGroup]?
    var swipe: SwipeTab?
    var you: YouTab?

    private let client: APIClient
    private var prefetched = false

    init(client: APIClient) {
        self.client = client
        review = ReviewQueue(client: client)
    }

    /// Loads each tab Today does not show, one after another, once per launch. A tab the user already opened keeps
    /// its own load.
    func prefetch() async {
        guard !prefetched else { return }
        prefetched = true
        if !review.loaded { await review.load() }
        if pipeline == nil, let groups = try? await client.pipeline(), pipeline == nil { pipeline = groups }
        if swipe == nil, let tab = try? await SwipeTab.load(client), swipe == nil { swipe = tab }
        if you == nil, let data = await YouTab.load(client, previous: nil), you == nil { you = data }
        await warmPhotos()
    }

    /// After the phone was offline: reloads Review and the Pipeline, quietly. A failed load keeps what shows. Swipe
    /// reloads on its next visit, since it holds swipes still waiting out their Undo.
    func refresh() async {
        await review.load()
        if let groups = try? await client.pipeline() { pipeline = groups }
    }

    /// The photos the tabs open with, after every tab's data: Review's faces and the first Swipe profiles framed
    /// (`FramedPhoto`), then the Pipeline's and Swipe's avatars.
    private func warmPhotos() async {
        Task.detached(priority: .background) { PhotoCache.prune() }
        let candidates = swipe?.candidates ?? []
        let faces = review.items.compactMap { $0.card?.leadPhotoUrl ?? $0.paidItem?.photoUrl }
        await FramedPhotoLoader.warm(faces + candidates.prefix(3).flatMap { $0.stills.prefix(3) })
        let cards = (pipeline ?? []).flatMap(\.cards).prefix(60)
        await PhotoCache.warm(cards.compactMap(\.leadPhotoUrl) + candidates.compactMap(\.stills.first))
    }
}

/// What the Swipe tab shows: the Swipe level, the layout and the candidates waiting.
struct SwipeTab {
    var swiping: AutonomyLevel
    var layout: SwipeLayout?
    var candidates: [SwipeCandidate]

    static func load(_ client: APIClient) async throws -> SwipeTab {
        let swiping = try await client.autonomy()["swipe"] ?? .off
        let layout = try await client.swipeLayout()
        return SwipeTab(swiping: swiping, layout: layout, candidates: try await client.swipes())
    }
}

/// The You tab's tiles and row values. Each is nil until its call first succeeds (the row then shows no value);
/// a failed reload keeps the last one.
struct YouTab {
    var dashboard: Dashboard?
    var pauses: Pauses?
    var autonomy: [String: AutonomyLevel]?
    var budget: Budget?
    var apps: [ConnectedApp]?
    var calendarConnected: Bool?
    var photos: [ProfilePhoto]?
    var lead: UIImage?
    /// The photo `lead` shows, so a new lead photo loads and an unchanged one does not.
    var leadID: Int?
    var ideas: [ProfileIdea] = []

    /// Starts from `previous`. Nil when cancelled, so a tab switch mid-load changes nothing.
    static func load(_ client: APIClient, previous: YouTab?) async -> YouTab? {
        var data = previous ?? YouTab()
        // One call after another, like every screen here; each failure keeps only its own value as it was.
        data.dashboard = (try? await client.dashboard()) ?? data.dashboard
        data.pauses = (try? await client.pauses()) ?? data.pauses
        data.autonomy = (try? await client.autonomy()) ?? data.autonomy
        data.budget = (try? await client.budget()) ?? data.budget
        data.apps = (try? await client.connectedApps()) ?? data.apps
        data.calendarConnected = (try? await client.calendarConnected()) ?? data.calendarConnected
        data.photos = (try? await client.photos()) ?? data.photos
        if let photos = data.photos {
            let onApps = YouSummary.datingApps(data.apps ?? []).map(\.app)
            var bios: [String: Bio] = [:]
            for app in onApps { bios[app] = try? await client.bio(app: app) }
            let voice = try? await client.voice()
            data.ideas = YouSummary.ideas(photos: photos, bios: bios, voice: voice, apps: onApps)
            let first = YourProfileView.ordered(photos).first
            if first?.id != data.leadID {
                var image: UIImage?
                if let first { image = (try? await client.photoImage(id: first.id)).flatMap(UIImage.init(data:)) }
                data.lead = image
                data.leadID = first?.id
            }
        }
        return Task.isCancelled ? nil : data
    }
}
