import SwiftUI

/// The user's own things, opening with the Dashboard headline: autopilot controls, preferences, connected apps, calendar,
/// profile (photos, bios and prompts, voice), notifications, the Haptics switch, privacy, the activity log, find and
/// purge, and Sign out.
struct YouView: View {
    let client: APIClient
    let signOut: () async throws -> Void
    /// The Dashboard headline did not load: the row reads "Dashboard", and the Dashboard screen shows the error.
    @State private var dashboardFailed = false

    @State private var confirmsSignOut = false
    @State private var signOutError: String?
    // Until it loads, the row is the headline's skeleton, so the list does not jump when it comes in.
    @State private var dashboard: Dashboard?
    /// The Haptics switch (`HapticsSetting`): kept on this phone only.
    @AppStorage(HapticsSetting.key) private var haptics = true
    @AppStorage(GuidedTour.seenKey) private var tourSeen = GuidedTour.seenByDefault
    /// The first row's id, to scroll back to.
    private static let top = "top"
    @State private var replayingOnboarding = false

    // `DCRM_OPEN=voice` pushes that screen on launch, for scripted simulator checks (see `Session.init`).
    @State private var opened = ProcessInfo.processInfo.environment["DCRM_OPEN"]

    var body: some View {
        ScrollViewReader { scroller in
            List {
                NavigationLink {
                    DashboardView(client: client)
                } label: {
                    if let dashboard {
                        DashboardHeadline(dashboard: dashboard)
                    } else if dashboardFailed {
                        Text("Dashboard")
                    } else {
                        SkeletonHeadline()
                    }
                }
                .id(Self.top)
                NavigationLink("Autopilot") { AutopilotView(client: client) }
                    .tourSpotlight(.you)
                NavigationLink("Preferences") { PreferencesView(client: client) }
                NavigationLink("Swipe layout") { swipeLayout }
                NavigationLink("Connected apps") { ConnectedAppsView(client: client) }
                NavigationLink("Calendar") { CalendarView(client: client) }
                Section {
                    NavigationLink("Photos") { PhotosView(client: client) }
                    NavigationLink("Bios and prompts") { BiosView(client: client) }
                    NavigationLink("Voice") { VoiceView(client: client) }
                } header: {
                    Text("Profile").foregroundStyle(Color.primary)
                }
                Section {
                    NavigationLink("Notifications") { NotificationsView(client: client) }
                    Toggle("Haptics", isOn: $haptics)
                        // Under the root `.tint(.primary)` an "on" switch is white on white in dark mode.
                        .tint(.green)
                        .onChange(of: haptics) { _, on in if on { Haptics.play(.press) } }  // so the user feels it is on
                    NavigationLink("Privacy") { PrivacyView(client: client) }
                    NavigationLink("Activity log") { ActivityLogView(client: client) }
                    NavigationLink("Find and purge") { PurgeView(client: client) }
                } header: {
                    Text("Settings").foregroundStyle(Color.primary)
                }
                Section {
                    // `MainTabView` shows the tour again, from Today. Back to the top first, so the tour's last step finds
                    // the Autopilot row on screen.
                    Button("Replay the tour") {
                        scroller.scrollTo(Self.top, anchor: .top)
                        tourSeen = false
                    }
                    Button("Replay onboarding") { replayingOnboarding = true }
                } header: {
                    Text("Help").foregroundStyle(Color.primary)
                }
                Section {
                    Button("Sign out") { confirmsSignOut = true }
                        .confirmationDialog("Sign out of Goodhour?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                            Button("Sign out", role: .destructive) { Task { await attemptSignOut() } }
                        } message: {
                            Text("This phone stops getting your notifications. Your other devices stay signed in.")
                        }
                    if let signOutError {
                        ErrorRow(text: signOutError) { await attemptSignOut() }
                    }
                } header: {
                    Text("Account").foregroundStyle(Color.primary)
                }
            }
            .navigationTitle("You")
        }
        .fullScreenCover(isPresented: $replayingOnboarding) {
            ReplayOnboarding(client: client) { replayingOnboarding = false }
        }
        .task {
            dashboard = try? await client.dashboard()
            dashboardFailed = dashboard == nil
        }
        .navigationDestination(item: $opened) { screen in
            switch screen {
            case "dashboard": DashboardView(client: client)
            case "autopilot": AutopilotView(client: client)
            case "voice": VoiceView(client: client)
            case "preferences": PreferencesView(client: client)
            case "connected-apps": ConnectedAppsView(client: client)
            case "calendar": CalendarView(client: client)
            case "swipe-layout": swipeLayout
            case "photos": PhotosView(client: client)
            case "bios": BiosView(client: client)
            case "notifications": NotificationsView(client: client)
            case "privacy": PrivacyView(client: client)
            case "activity-log": ActivityLogView(client: client)
            case "purge": PurgeView(client: client)
            default: EmptyView()
            }
        }
    }

    private func attemptSignOut() async {
        do {
            try await signOut()
        } catch {
            signOutError = "You're still signed in: the server could not be reached, so this phone still gets your notifications. Tap to try again."
        }
    }

    private var swipeLayout: some View {
        List { SwipeLayoutSection(client: client) }.navigationTitle("Swipe layout")
    }
}

/// Onboarding again from the start, for an account that already finished it, in a new account's order: the welcome,
/// the welcome carousel, then every setup page with the answers already saved filled in. Nothing is reset; leaving
/// early keeps what was already set.
struct ReplayOnboarding: View {
    let client: APIClient
    let finish: () -> Void
    @State private var welcome = true
    @State private var intro = true

    var body: some View {
        ZStack {
            if intro {
                WelcomeCarousel { withAnimation(.easeInOut(duration: 0.35)) { intro = false } }
                    .transition(.opacity)
            } else {
                SetupView(client: client, firstRun: true, finish: finish)
                    .transition(.opacity)
            }
        }
        // Goodhour's first line waits for the welcome to go before it types.
        .environment(\.tourHeld, welcome)
        .overlay {
            if welcome {
                Welcome(newAccount: true) {
                    withAnimation(.easeInOut(duration: 0.3)) { welcome = false }
                }
                .transition(.opacity)
            }
        }
        .modifier(MotionReducedReader())
    }
}
