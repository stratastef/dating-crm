import SwiftUI

/// The user's own things, grouped the way iOS Settings groups them. On top, the user's profile row (lead photo, the
/// dating apps they are on, ideas for their profile), which opens `YourProfileView`, and two tiles: Autopilot's
/// state and this week's good dates per hour. Then the groups: how Goodhour works for you (Autopilot, What you want,
/// Swipe layout), Connections (Connected apps, Calendar), Settings (Notifications, Privacy, Haptics), Your data
/// (Activity log, Find and purge), Help, and Sign out. Each row shows its current value.
struct YouView: View {
    let client: APIClient
    /// Holds the tiles and row values (`YouTab`), prefetched at launch, so the tab opens with them.
    let cache: TabCache
    let signOut: () async throws -> Void

    @State private var confirmsSignOut = false
    @State private var signOutError: String?
    /// Loaded, but never with the dashboard: its call failed.
    private var dashboardFailed: Bool { cache.you != nil && dashboard == nil }
    private var dashboard: Dashboard? { cache.you?.dashboard }
    private var pauses: Pauses? { cache.you?.pauses }
    private var autonomy: [String: AutonomyLevel]? { cache.you?.autonomy }
    private var budget: Budget? { cache.you?.budget }
    private var apps: [ConnectedApp]? { cache.you?.apps }
    private var calendarConnected: Bool? { cache.you?.calendarConnected }
    private var photos: [ProfilePhoto]? { cache.you?.photos }
    private var lead: UIImage? { cache.you?.lead }
    private var ideas: [ProfileIdea] { cache.you?.ideas ?? [] }
    /// The Haptics switch (`HapticsSetting`): kept on this phone only.
    @AppStorage(HapticsSetting.key) private var haptics = true
    @AppStorage(GuidedTour.seenKey) private var tourSeen = GuidedTour.seenByDefault
    @AppStorage(DeveloperMode.key) private var developerMode = false
    /// The first row's id, to scroll back to.
    private static let top = "top"
    @State private var replayingOnboarding = false

    // `DCRM_OPEN=voice` pushes that screen on launch, for scripted simulator checks (see `Session.init`). The tiles
    // push through it too.
    @State private var opened = ProcessInfo.processInfo.environment["DCRM_OPEN"]

    private var autopilot: (title: String, detail: String)? {
        guard let pauses, let autonomy else { return nil }
        return YouSummary.autopilot(pauses: pauses, autonomy: autonomy, budget: budget)
    }

    var body: some View {
        ScrollViewReader { scroller in
            List {
                Section {
                    NavigationLink { YourProfileView(client: client) } label: { profileRow }
                }
                .id(Self.top)
                Section {
                    HStack(spacing: 10) {
                        tile(
                            "autopilot", label: "Autopilot", dot: autopilot?.title == "On",
                            value: autopilot?.title ?? "–", detail: autopilot?.detail ?? "")
                        .tourSpotlight(.you)
                        tile(
                            "dashboard", label: "This week", dot: false,
                            value: dashboard?.thisWeek.map(Self.rate) ?? "–",
                            detail: dashboard?.thisWeek == nil
                                ? (dashboardFailed ? "Open the Dashboard" : "No time recorded yet") : "good dates per hour")
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                Section {
                    NavigationLink { AutopilotView(client: client) } label: {
                        SettingsLabel(title: "Autopilot", symbol: "bolt", value: autopilot?.title)
                    }
                    NavigationLink { PreferencesView(client: client) } label: {
                        SettingsLabel(title: "What you want", symbol: "heart")
                    }
                    NavigationLink { swipeLayout } label: {
                        SettingsLabel(title: "Swipe layout", symbol: "square.stack")
                    }
                } header: {
                    header("How Goodhour works for you")
                }
                Section {
                    NavigationLink { ConnectedAppsView(client: client) } label: {
                        SettingsLabel(
                            title: "Connected apps", symbol: "link", value: appsValue,
                            attention: apps?.contains { $0.state == .broken } == true)
                    }
                    NavigationLink { CalendarView(client: client) } label: {
                        SettingsLabel(title: "Calendar", symbol: "calendar", value: calendarConnected.map { $0 ? "Connected" : "Off" })
                    }
                } header: {
                    header("Connections")
                }
                Section {
                    NavigationLink { NotificationsView(client: client) } label: {
                        SettingsLabel(title: "Notifications", symbol: "bell")
                    }
                    NavigationLink { PrivacyView(client: client) } label: {
                        SettingsLabel(title: "Privacy", symbol: "lock")
                    }
                    Toggle(isOn: $haptics) {
                        SettingsLabel(title: "Haptics", symbol: "iphone.radiowaves.left.and.right")
                    }
                    // Under the root `.tint(.primary)` an "on" switch is white on white in dark mode.
                    .tint(.green)
                    .onChange(of: haptics) { _, on in if on { Haptics.play(.press) } }  // so the user feels it is on
                } header: {
                    header("Settings")
                }
                Section {
                    NavigationLink { ActivityLogView(client: client) } label: {
                        SettingsLabel(title: "Activity log", symbol: "list.bullet")
                    }
                    NavigationLink { PurgeView(client: client) } label: {
                        SettingsLabel(title: "Find and purge", symbol: "trash")
                    }
                } header: {
                    header("Your data")
                }
                Section {
                    // `MainTabView` shows the tour again, from Today. Back to the top first, so the tour's last step
                    // finds the Autopilot tile on screen.
                    Button {
                        scroller.scrollTo(Self.top, anchor: .top)
                        tourSeen = false
                    } label: {
                        SettingsLabel(title: "Replay the tour", symbol: "arrow.counterclockwise")
                    }
                    Button { replayingOnboarding = true } label: {
                        SettingsLabel(title: "Replay onboarding", symbol: "sparkles")
                    }
                    if developerMode {
                        // Shown only while on, so turning it off is one tap; a long press on the version turns it on.
                        Toggle(isOn: $developerMode) {
                            SettingsLabel(title: "Developer mode", symbol: "hammer")
                        }
                        .tint(.green)
                    }
                } header: {
                    header("Help")
                } footer: {
                    versionLine
                }
                Section {
                    Button { confirmsSignOut = true } label: {
                        SettingsLabel(title: "Sign out", symbol: "rectangle.portrait.and.arrow.right")
                    }
                    .confirmationDialog("Sign out of Goodhour?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                        Button("Sign out", role: .destructive) { Task { await attemptSignOut() } }
                    } message: {
                        Text("This phone stops getting your notifications. Your other devices stay signed in.")
                    }
                    if let signOutError {
                        ErrorRow(text: signOutError) { await attemptSignOut() }
                    }
                }
            }
            // The root sets `.plain`; You is grouped like iOS Settings.
            .listStyle(.insetGrouped)
            .navigationTitle("You")
            .refreshable { await load() }
            // Again on every return, so a value changed on an inner screen shows here.
            .task { await load() }
        }
        .fullScreenCover(isPresented: $replayingOnboarding) {
            ReplayOnboarding(client: client) { replayingOnboarding = false }
        }
        .navigationDestination(item: $opened) { screen in
            switch screen {
            case "dashboard": DashboardView(client: client)
            case "autopilot": AutopilotView(client: client)
            case "profile": YourProfileView(client: client)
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

    /// The lead photo (or a person symbol), "Your profile", the dating apps as dots, and the ideas count.
    private var profileRow: some View {
        HStack(spacing: 14) {
            Group {
                if let lead {
                    Image(uiImage: lead).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.accentSoft)
                }
            }
            .frame(width: 60, height: 60)
            .clipShape(.circle)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Your profile").font(.title3.bold())
                let onApps = YouSummary.datingApps(apps ?? [])
                if !onApps.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(onApps) { app in
                            HStack(spacing: 5) {
                                AppDot(state: app.state)
                                Text(app.app.capitalized)
                            }
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                }
                Text(profileLine).font(.subheadline).foregroundStyle(ideas.isEmpty ? AnyShapeStyle(Color.secondaryText) : AnyShapeStyle(Color.accent))
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var profileLine: String {
        if !ideas.isEmpty { return "\(ideas.count) idea\(ideas.count == 1 ? "" : "s") for your profile" }
        guard let photos else { return "Photos, bios and voice" }
        return photos.isEmpty ? "Add your photos" : "\(photos.count) photo\(photos.count == 1 ? "" : "s"), bios and voice"
    }

    /// "Tinder" when one app is connected; "Sign in" when one broke; nil until loaded.
    private var appsValue: String? {
        guard let apps else { return nil }
        if apps.contains(where: { $0.state == .broken }) { return "Sign in" }
        let connected = apps.filter { $0.state == .connected }.map { $0.app.capitalized }
        return connected.isEmpty ? "None" : YouSummary.sentence(connected)
    }

    /// A tap target in a tile: its label, its value large, and what the value means. Pushes `screen` through `opened`.
    private func tile(_ screen: String, label: String, dot: Bool, value: String, detail: String) -> some View {
        Button { opened = screen } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if dot { Circle().fill(Color.green).frame(width: 8, height: 8) }
                    Text(label)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondaryText)
                Text(value)
                    .font(.title2.bold())
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .padding(13)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// "Goodhour 1.0 (42)". A long press turns on developer mode: token paste and Hinge on Connect.
    private var versionLine: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return Text("Goodhour \(version) (\(build))")
            .font(.footnote)
            .foregroundStyle(.secondaryText)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 8)
            .contentShape(.rect)
            .onLongPressGesture(minimumDuration: 2) {
                guard !developerMode else { return }
                Haptics.play(.done)
                withAnimation { developerMode = true }
            }
    }

    private func header(_ title: String) -> some View {
        Text(title).foregroundStyle(.secondaryText)  // the system grey is under 4.5:1
    }

    private func load() async {
        guard let loaded = await YouTab.load(client, previous: cache.you) else { return }
        cache.you = loaded  // all at once, so rows do not change one by one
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

    private static func rate(_ perHour: Double) -> String {
        perHour.formatted(.number.precision(.fractionLength(2)))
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
    @State private var handoff = WelcomeHandoff()

    var body: some View {
        ZStack {
            if intro {
                WelcomeCarousel { withAnimation(.easeInOut(duration: 0.35)) { intro = false } }
                    .environment(\.welcomeHandoff, welcome ? handoff : nil)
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
                Welcome(newAccount: true, handoff: handoff) {
                    withAnimation(.easeInOut(duration: 0.3)) { welcome = false }
                }
                .transition(.opacity)
            }
        }
        .modifier(MotionReducedReader())
    }
}
