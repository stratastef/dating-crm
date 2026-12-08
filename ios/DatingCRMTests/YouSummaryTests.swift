import Foundation
import Testing
@testable import DatingCRM

struct YouSummaryTests {
    private let running: [String: AutonomyLevel] = ["chat": .autopilot, "swipe": .fullAutopilot, "profile": .copilot]

    @Test func autopilotIsOnWithTheJobsItRunsAlone() {
        let state = YouSummary.autopilot(pauses: Pauses(), autonomy: running, budget: nil)

        #expect(state.title == "On")
        #expect(state.detail == "Chat and swipes")
    }

    @Test func autopilotNamesTheAppsPausedOnTheirOwn() {
        let state = YouSummary.autopilot(pauses: Pauses(all: false, apps: ["tinder"]), autonomy: running, budget: nil)

        #expect(state.detail == "Chat and swipes · Tinder paused")
    }

    @Test func autopilotIsPausedWhenEverythingIsOrTheBudgetIsReached() {
        #expect(YouSummary.autopilot(pauses: Pauses(all: true), autonomy: running, budget: nil).title == "Paused")
        let spent = Budget(spendUsd: 30, capUsd: 30, paused: true)
        #expect(YouSummary.autopilot(pauses: Pauses(), autonomy: running, budget: spent).title == "Paused")
    }

    @Test func autopilotIsCopilotOrOffWhenNoJobRunsAlone() {
        #expect(YouSummary.autopilot(pauses: Pauses(), autonomy: ["chat": .copilot], budget: nil).title == "Copilot")
        #expect(YouSummary.autopilot(pauses: Pauses(), autonomy: [:], budget: nil).title == "Off")
    }

    @Test func connectedAppsPutWhatNeedsTheUserFirst() {
        let apps = [
            ConnectedApp(app: "bumble", state: .noConnector, alert: nil),
            ConnectedApp(app: "tinder", state: .connected, alert: nil),
            ConnectedApp(app: "hinge", state: .broken, alert: nil),
        ]

        #expect(YouSummary.sortedForAttention(apps).map(\.app) == ["hinge", "tinder", "bumble"])
        #expect(YouSummary.datingApps(apps).map(\.app) == ["hinge", "tinder"])
    }

    @Test func ideasStartWithAddingPhotosWhenThereAreNone() {
        let ideas = YouSummary.ideas(photos: [], bios: [:], voice: nil, apps: [])

        #expect(ideas.map(\.id) == ["photos"])
        #expect(ideas.first?.target == .photos)
    }

    @Test func ideasOfferRankingEditsAndMissingBiosAtMostThree() {
        let edit = PhotoEdit(crop: nil, exposure: 1.2, colour: 1)
        let photos = [
            ProfilePhoto(id: 1, rank: 1, reason: nil, suggestedEdit: nil, edit: nil),
            ProfilePhoto(id: 2, rank: 2, reason: nil, suggestedEdit: edit, edit: nil),
            ProfilePhoto(id: 3, rank: nil, reason: nil, suggestedEdit: nil, edit: nil),
        ]

        let ideas = YouSummary.ideas(photos: photos, bios: [:], voice: nil, apps: ["tinder"])

        #expect(ideas.map(\.id) == ["rank", "edit-2", "more"])
        #expect(ideas[1].text == "Photo 2: a light edit is ready (brighter).")
    }

    @Test func ideasAskForTheVoiceAnswersAndEachMissingBio() {
        let photos = (1...4).map { ProfilePhoto(id: $0, rank: $0, reason: nil, suggestedEdit: nil, edit: nil) }
        let voice = Voice(questions: ["How do you text?"], answers: [:])

        let ideas = YouSummary.ideas(
            photos: photos, bios: ["hinge": Bio(bio: "Hi")], voice: voice, apps: ["tinder", "hinge"])

        #expect(ideas.map(\.id) == ["voice", "bio-tinder"])
    }

    @Test func listsReadAsASentence() {
        #expect(YouSummary.sentence(["chat"]) == "chat")
        #expect(YouSummary.sentence(["chat", "swipes", "profiles"]) == "chat, swipes and profiles")
    }
}
