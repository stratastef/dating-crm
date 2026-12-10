import SwiftUI

@main
struct DatingCRMApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var session = Session()
    @State private var timer = ForegroundTimer()
    // App state lives as long as the process: the splash shows on a cold launch, never on a resume.
    @State private var splash = true
    @State private var todayLoaded = false
    /// The welcome carousel has been seen or skipped in this run of the app. A new account sees it before setup.
    /// Scripted setup checks (`DCRM_SETUP`, see `Session.init`) go straight to setup.
    @State private var introDone = ProcessInfo.processInfo.environment["DCRM_SETUP"] != nil
    /// Set by a sign-in to whether it created the account, while the welcome shows.
    @State private var welcome: Bool?
    /// The welcome's mark glides into the carousel's first page; made anew for each welcome.
    @State private var handoff = WelcomeHandoff()
    @Environment(\.scenePhase) private var scenePhase

    /// Which of the three roots shows, for the cross-fade between them.
    private var root: Int {
        session.client == nil ? 0 : session.isNewAccount ? 1 : 2
    }

    var body: some Scene {
        WindowGroup {
            // A ZStack, not a Group: a Group would give each screen its own copy of the modifiers below, so the
            // splash and the sign-in haptic would start over when sign-in hands over to the tabs.
            ZStack {
                if session.client != nil, session.isNewAccount, !introDone {
                    // Onboarding opens on the welcome carousel, then setup, then the tabs and the guided tour.
                    WelcomeCarousel { withAnimation(.easeInOut(duration: 0.35)) { introDone = true } }
                        .modifier(MotionReducedReader())
                        .environment(\.welcomeHandoff, welcome == true ? handoff : nil)
                        .transition(.opacity)
                } else if let client = session.client, session.isNewAccount {
                    SetupView(client: client, firstRun: true) { session.isNewAccount = false }
                        .transition(.opacity)
                } else if let client = session.client {
                    let push = appDelegate.push
                    MainTabView(client: client, push: push) {
                        try await session.signOut()
                        PhotoCache.clear()  // the next account sees none of these photos
                    }
                        .task {
                            // A scripted simulator check (see `Session.init`) cannot answer the permission alert.
                            if ProcessInfo.processInfo.environment["DCRM_TOKEN"] == nil { await push.requestPermission() }
                        }
                        // Runs again when Apple delivers the device token.
                        .task(id: push.deviceToken) { await push.register(with: client) }
                        .transition(.opacity)
                } else {
                    SignInView(session: session)
                        .transition(.opacity)
                }
            }
            // Sign-in, setup and the tabs cross-fade into each other instead of swapping in one frame.
            .animation(.easeInOut(duration: 0.45), value: root)
            .environment(\.todayLoaded) { todayLoaded = true }
            .environment(\.splashShowing, splash)
            // The guided tour starts once the splash has gone, never underneath it.
            .environment(\.tourHeld, splash || welcome != nil)
            // No scroll bars anywhere, like other dating apps. An environment value, so every scroll view and list
            // below inherits it, including sheets and pushed screens.
            .scrollIndicators(.hidden)
            .overlay {
                if splash {
                    // Only the tabs open on Today, whose data the splash waits for.
                    Splash(ready: todayLoaded || session.client == nil || session.isNewAccount) {
                        splash = false  // it has already faded itself out
                    }
                    .modifier(MotionReducedReader())
                }
            }
            .overlay {
                if let newAccount = welcome {
                    Welcome(newAccount: newAccount, handoff: newAccount && !introDone ? handoff : nil) {
                        withAnimation(.easeInOut(duration: 0.3)) { welcome = nil }
                    }
                    .modifier(MotionReducedReader())
                    .transition(.opacity)
                }
            }
            // A sign-in, never a launch that restores the session: the welcome. Sign-in itself has gone.
            .onChange(of: session.client != nil) { was, now in
                if !was && now {
                    handoff = WelcomeHandoff()
                    welcome = session.isNewAccount
                }
            }
            // The sign-in code accepted (or a developer sign-in), as the server answered. A new account gets the hour
            // from `Welcome` instead.
            .haptic(.done, trigger: session.client != nil) { was, now in !was && now && !session.isNewAccount }
            .onChange(of: scenePhase, initial: true) { _, phase in
                // shortcut: a stretch is lost if the app is killed in the foreground or iOS suspends it before
                // the request is sent; store unsent stretches on disk if the dashboard needs exact hours.
                if let seconds = timer.phaseChanged(active: phase == .active, now: .now), let client = session.client {
                    Task { try? await client.recordTime(seconds: seconds) }
                }
                // Tinder syncs from the phone, at most every half hour, while the app is open (`TinderPhoneSync`).
                if phase == .active, let client = session.client, !session.isNewAccount {
                    TinderPhoneSync.shared.runIfDue(client: client)
                }
            }
        }
    }
}
