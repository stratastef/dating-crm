import Foundation

/// The one-line states the You page shows without opening a screen: Autopilot, the dating apps, and the ideas for the
/// user's own profile. Pure, so the wording is tested without a server.
enum YouSummary {
    /// Autopilot in a word ("On", "Paused", "Copilot", "Off") and what that means now.
    static func autopilot(pauses: Pauses, autonomy: [String: AutonomyLevel], budget: Budget?) -> (title: String, detail: String) {
        if pauses.all { return ("Paused", "Nothing runs alone until you resume") }
        if budget?.paused == true { return ("Paused", "The AI budget is used up this month") }
        let alone = AutonomySections.jobs.filter { (autonomy[$0.key] ?? .off) >= .autopilot }
        guard !alone.isEmpty else {
            let drafts = AutonomySections.jobs.contains { autonomy[$0.key] == .copilot }
            return drafts ? ("Copilot", "Drafts for you to send") : ("Off", "Nothing runs alone")
        }
        var detail = sentence(alone.map { jobNoun[$0.key] ?? $0.title.lowercased() })
        detail = detail.prefix(1).uppercased() + detail.dropFirst()
        if !pauses.apps.isEmpty {
            detail += " · \(sentence(pauses.apps.sorted().map(\.capitalized))) paused"
        }
        return ("On", detail)
    }

    /// The dating apps the user is on, for the dots under their profile: connected or broken, broken first.
    static func datingApps(_ apps: [ConnectedApp]) -> [ConnectedApp] {
        apps.filter { $0.state == .connected || $0.state == .broken }.sorted { ($0.state == .broken ? 0 : 1) < ($1.state == .broken ? 0 : 1) }
    }

    /// Connected apps with what needs the user first: broken, then not connected, then the rest in the server's order.
    static func sortedForAttention(_ apps: [ConnectedApp]) -> [ConnectedApp] {
        let order: [ConnectorState: Int] = [.broken: 0, .notConnected: 1, .connected: 2, .copilotOnly: 3, .noConnector: 4]
        return apps.enumerated().sorted { a, b in
            let (x, y) = (order[a.element.state] ?? 5, order[b.element.state] ?? 5)
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
    }

    /// Up to three things that would make the user's own profile better, most useful first. Built from what the
    /// server already has: photos (ranked or not, edits on offer), the accepted bio per app, the voice answers.
    /// `apps` are the dating apps the user is on.
    static func ideas(photos: [ProfilePhoto], bios: [String: Bio], voice: Voice?, apps: [String]) -> [ProfileIdea] {
        var ideas: [ProfileIdea] = []
        if photos.isEmpty {
            ideas.append(ProfileIdea(id: "photos", text: "Add your photos. Goodhour ranks them and picks your lead.", target: .photos))
        } else {
            if photos.contains(where: { $0.rank == nil }) {
                ideas.append(ProfileIdea(id: "rank", text: "Let Goodhour rank your photos and pick your lead.", target: .photos))
            }
            for (index, photo) in photos.enumerated() {
                if let edit = photo.suggestedEdit, !edit.summary.isEmpty {
                    ideas.append(ProfileIdea(
                        id: "edit-\(photo.id)", text: "Photo \(photo.rank ?? index + 1): a light edit is ready (\(edit.summary)).",
                        target: .photos))
                }
            }
            if photos.count < 4 {
                let more = 4 - photos.count
                ideas.append(ProfileIdea(
                    id: "more", text: "Add \(more) more photo\(more == 1 ? "" : "s") so Goodhour has a full set to rank.",
                    target: .photos))
            }
        }
        if let voice, !voice.questions.isEmpty, voice.answers.values.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            ideas.append(ProfileIdea(id: "voice", text: "Answer the voice questions so drafts sound like you.", target: .voice))
        }
        for app in apps where (bios[app]?.bio ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            ideas.append(ProfileIdea(
                id: "bio-\(app)", text: "Add your \(app.capitalized) bio. Goodhour rewrites it in your voice.", target: .bios))
        }
        return Array(ideas.prefix(3))
    }

    /// "Chat", "chat and swipes", "chat, swipes and profiles".
    static func sentence(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        default: items.dropLast().joined(separator: ", ") + " and " + items.last!
        }
    }

    private static let jobNoun = ["chat": "chat", "swipe": "swipes", "profile": "profiles"]
}

/// One idea for the user's own profile, and the screen that acts on it.
struct ProfileIdea: Identifiable, Equatable {
    enum Target { case photos, bios, voice }

    let id: String
    let text: String
    let target: Target
}

extension AutonomyLevel: Comparable {
    private var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.order < rhs.order }
}
