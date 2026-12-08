import SwiftUI

/// Autopilot on one screen: the master switch (on unless everything is paused), each job's level, the limits
/// (quiet hours, AI budget, swipes), and a switch per dating app. Each job and limit opens a short screen of its own,
/// and every change saves by itself.
struct AutopilotView: View {
    let client: APIClient

    @State private var apps: [String] = []
    @State private var pauses = Pauses()
    @State private var autonomy: [String: AutonomyLevel] = [:]
    @State private var budget: Budget?
    @State private var cap = ""
    @State private var limits: SwipeLimits?
    @State private var perRun = ""
    @State private var perDay = ""
    @State private var settings: UserSettings?
    @State private var error: String?
    @State private var loaded = false
    @State private var haptic: Haptic?

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            if loaded {
                masterSection
                jobsSection
                limitsSection
                appsSection
            } else if error == nil {
                SkeletonRows(kind: .toggle, count: 6)
            }
        }
        .listStyle(.insetGrouped)
        .tint(.green)
        .haptic(haptic)
        .navigationTitle("Autopilot")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await run {
                pauses = try await client.pauses()
                autonomy = try await client.autonomy()
                show(try await client.budget())
                show(try await client.swipeLimits())
                settings = try await client.settings()
                apps = Set(try await client.cards().map(\.app)).sorted()
            }
            loaded = true
        }
    }

    // MARK: Sections

    private var masterSection: some View {
        Section {
            Toggle(isOn: Binding { !pauses.all } set: { setPaused(!$0, app: nil) }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Autopilot").font(.headline)
                    Text(YouSummary.autopilot(pauses: pauses, autonomy: autonomy, budget: budget).detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                }
            }
        } footer: {
            explanation("Off pauses everything the app does alone. What you tap yourself still happens.")
        }
    }

    private var jobsSection: some View {
        Section {
            ForEach(AutonomySections.jobs, id: \.key) { job in
                NavigationLink {
                    List {
                        AutonomySections(levels: autonomy, only: job.key) { key, level in
                            haptic = Haptic(.tick)
                            Task { await run { autonomy = try await client.setAutonomy(job: key, level: level) } }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .navigationTitle(job.title)
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    SettingsLabel(title: job.title, symbol: Self.symbol(job.key), value: (autonomy[job.key] ?? .off).title)
                }
            }
        } header: {
            header("Jobs")
        } footer: {
            explanation("You can change these any time.")
        }
    }

    private var limitsSection: some View {
        Section {
            NavigationLink { quietHours } label: {
                SettingsLabel(title: "Quiet hours", symbol: "moon", value: settings.map(Self.window))
            }
            NavigationLink { budgetEditor } label: {
                SettingsLabel(
                    title: "AI budget", symbol: "dollarsign.circle", value: budget?.spentOfCap,
                    attention: budget?.paused == true)
            }
            NavigationLink { swipeEditor } label: {
                SettingsLabel(
                    title: "Swipes", symbol: "slider.horizontal.3",
                    value: limits.map { "\($0.swipesPerRun) a run · \($0.swipesPerDay) a day" })
            }
        } header: {
            header("Limits")
        }
    }

    @ViewBuilder private var appsSection: some View {
        let shown = Set(apps).union(pauses.apps).sorted()
        if !shown.isEmpty {
            Section {
                ForEach(shown, id: \.self) { app in
                    Toggle(app.capitalized, isOn: Binding { !pauses.apps.contains(app) } set: { setPaused(!$0, app: app) })
                }
            } header: {
                header("Per app")
            } footer: {
                explanation("Off pauses autopilot on that app only.")
            }
        }
    }

    // MARK: Limit screens

    private var quietHours: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            Section {
                if let settings {
                    Picker("From", selection: nightHour(\.nightWindowStart, settings)) { hours }
                    Picker("Until", selection: nightHour(\.nightWindowEnd, settings)) { hours }
                }
            } footer: {
                explanation("Autopilot sends nothing between these times, in your time zone. A reply due then goes out just after.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Quiet hours")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var budgetEditor: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            Section {
                if let budget {
                    LabeledContent("Spent this month") {
                        Text(budget.spentOfCap).foregroundStyle(Color.primary)  // the system grey is under 4.5:1
                    }
                    if budget.paused {
                        Label("The budget is reached. Autopilot is paused until next month or a higher cap.",
                              systemImage: "exclamationmark.triangle")
                    }
                }
                LabeledContent("Monthly cap in USD") {
                    TextField("30", text: $cap)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                explanation("Saves as you type. When the month's AI spend reaches the cap, autopilot pauses until next month.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("AI budget")
        .navigationBarTitleDisplayMode(.inline)
        .autosave(Double(cap), saved: budget?.capUsd) { usd in
            guard let usd else { return }
            await run { show(try await client.setBudgetCap(usd)) }
        }
    }

    private var swipeEditor: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            Section {
                LabeledContent("Swipes per run") {
                    TextField("1 to 10", text: $perRun)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Swipes per day") {
                    TextField("1 to 100", text: $perDay)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                explanation("""
                How many profiles autopilot may swipe on for each app: per hourly run, 1 to 10, and per day, 1 to 100. \
                Keep them low: fast swiping can get an account banned. Saves as you type.
                """)
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Swipes")
        .navigationBarTitleDisplayMode(.inline)
        .autosave(typedLimits, saved: limits) { typed in
            guard let typed else { return }
            await run { show(try await client.setSwipeLimits(typed)) }
        }
    }

    // MARK: Helpers

    private var hours: some View {
        ForEach(0..<24, id: \.self) { hour in
            let time = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now)!
            Text(time.formatted(date: .omitted, time: .shortened)).tag(hour)
        }
    }

    /// "11 PM – 8 AM".
    static func window(_ settings: UserSettings) -> String {
        func time(_ hour: Int) -> String {
            Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now)!
                .formatted(.dateTime.hour())
        }
        return "\(time(settings.nightWindowStart)) – \(time(settings.nightWindowEnd))"
    }

    private static func symbol(_ job: String) -> String {
        switch job {
        case "chat": "bubble.left"
        case "swipe": "square.stack"
        default: "sparkles"
        }
    }

    private func nightHour(_ end: WritableKeyPath<UserSettings, Int>, _ current: UserSettings) -> Binding<Int> {
        Binding {
            current[keyPath: end]
        } set: { hour in
            var changed = current
            changed[keyPath: end] = hour
            Task {
                await run { settings = try await client.setNightWindow(start: changed.nightWindowStart, end: changed.nightWindowEnd) }
            }
        }
    }

    /// What the user typed, when both numbers are in range; nil otherwise, so nothing saves.
    private var typedLimits: SwipeLimits? {
        guard let perRun = Int(perRun), let perDay = Int(perDay), (1...10).contains(perRun), (1...100).contains(perDay)
        else { return nil }
        return SwipeLimits(swipesPerRun: perRun, swipesPerDay: perDay)
    }

    private func header(_ title: String) -> some View {
        Text(title).foregroundStyle(.secondaryText)  // the system grey is under 4.5:1
    }

    private func explanation(_ text: String) -> some View {
        Text(text).fontDesign(.serif).foregroundStyle(.secondaryText)
    }

    private func setPaused(_ on: Bool, app: String?) {
        haptic = Haptic(on ? .thud : .press)
        Task { await run { pauses = try await client.setPaused(on, app: app) } }
    }

    private func show(_ budget: Budget) {
        self.budget = budget
        cap = budget.capUsd.formatted(.number.grouping(.never))
    }

    private func show(_ limits: SwipeLimits) {
        self.limits = limits
        perRun = String(limits.swipesPerRun)
        perDay = String(limits.swipesPerDay)
    }

    private func run(_ action: () async throws -> Void) async {
        do {
            try await action()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
