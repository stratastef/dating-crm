import SwiftUI

/// The app once signed in: five tabs, opening on Today (ADR 0005). Each tab has its own navigation stack.
struct MainTabView: View {
    enum AppTab: String { case today, review, pipeline, swipe, you }

    let client: APIClient
    let push: Push
    let signOut: () async throws -> Void

    // `DCRM_TAB=review` opens another tab, for scripted simulator checks (see `Session.init`).
    @State private var selection = AppTab(rawValue: ProcessInfo.processInfo.environment["DCRM_TAB"] ?? "") ?? .today
    // From Today's review summary.
    @State private var reviewCount = 0
    @AppStorage(BlurredFace.key) private var blurPhotos = false
    // The guided tour (`GuidedTour`): shown while false. You > Replay the tour sets it false again.
    @AppStorage(GuidedTour.seenKey) private var tourSeen = GuidedTour.seenByDefault
    @State private var tourStep = 0
    @State private var tourHaptic: Haptic?
    @Environment(\.tourHeld) private var tourHeld
    @Environment(\.splashShowing) private var splashShowing
    @State private var spotlights = TourSpotlights()
    /// What the other tabs show, prefetched once Today has loaded (`TabCache`).
    @State private var cache: TabCache
    /// Offline or not, for the status strip; coming back online reloads the tabs.
    @State private var connectivity = Connectivity()

    init(client: APIClient, push: Push, signOut: @escaping () async throws -> Void) {
        self.client = client
        self.push = push
        self.signOut = signOut
        _cache = State(initialValue: TabCache(client: client))
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Today", systemImage: "calendar", value: .today) {
                TodayView(client: client, openReview: { selection = .review }, reviewCount: $reviewCount)
            }
            Tab("Review", systemImage: "checklist", value: .review) {
                NavigationStack {
                    QueueView(
                        client: client, review: cache.review,
                        writingBack: cache.pipeline?.first { $0.group == "waiting_for_them" }?.cards ?? [],
                        openSwipe: { selection = .swipe }
                    )
                }
            }
            .badge(reviewCount)
            Tab("Pipeline", systemImage: "person.2", value: .pipeline) {
                PipelineView(client: client, push: push, cache: cache)
            }
            Tab("Swipe", systemImage: "rectangle.stack", value: .swipe) {
                NavigationStack { SwipeView(client: client, cache: cache) }
            }
            Tab("You", systemImage: "person.crop.circle", value: .you) {
                NavigationStack { YouView(client: client, cache: cache, signOut: signOut) }
            }
        }
        .modifier(StatusStrip(client: client, tab: selection, connectivity: connectivity))
        .overlay {
            if !tourSeen && !tourHeld {
                GuidedTourOverlay(
                    index: $tourStep, selection: $selection, haptic: $tourHaptic, spotlights: spotlights
                ) {
                    withAnimation(.easeInOut(duration: 0.3)) { tourSeen = true }
                }
                .transition(.opacity)
            }
        }
        .haptic(tourHaptic)
        .environment(\.tourSpotlights, spotlights)
        // The tour starts with its welcome, on Today.
        .onChange(of: tourSeen, initial: true) { _, seen in
            if !seen { tourStep = 0; selection = GuidedTour.steps[0].tab }
        }
        // Black and white: buttons, links and the selected tab never take the accent.
        .tint(.primary)
        .listStyle(.plain)
        .modifier(MotionReducedReader())
        // A tapped push opens its card, which the Pipeline shows.
        .onChange(of: push.openedCardID, initial: true) { _, id in
            if id != nil { selection = .pipeline }
        }
        // Blur photos is the server's setting; a change made on another phone shows from the next launch.
        .task {
            if let settings = try? await client.settings() { blurPhotos = settings.blurPhotos }
        }
        // The other tabs load behind Today once the splash has gone (Today has loaded by then), so their first
        // visit shows content, not a skeleton. Once per launch.
        .task(id: splashShowing) {
            if !splashShowing { await cache.prefetch() }
        }
        // Back online: the tabs quietly catch up on what changed meanwhile, keeping what shows until then.
        .onChange(of: connectivity.reconnects) {
            Task { await cache.refresh() }
        }
    }
}
