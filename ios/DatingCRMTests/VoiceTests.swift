import Foundation
import Testing
@testable import DatingCRM

struct VoiceTests {
    let server = StubServer()

    @Test func readsTheServersQuestionsAndTheUsersAnswers() async throws {
        server.respond("""
        {"questions": ["How do you open?", "Emoji or not?"], "answers": {"How do you open?": "A joke"}, "profile": null}
        """)

        let voice = try await server.client().voice()

        #expect(voice == Voice(questions: ["How do you open?", "Emoji or not?"], answers: ["How do you open?": "A joke"]))
        let request = try #require(server.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://crm.test/voice")
    }

    @Test func savesTheAnswersKeyedByTheQuestionsExactText() async throws {
        server.respond("""
        {"questions": ["How do you open?"], "answers": {"How do you open?": "A joke", "Use_of CAPS?": "Never"},
         "profile": "Dry."}
        """)
        let answers = ["How do you open?": "A joke", "Use_of CAPS?": "Never"]

        let saved = try await server.client().saveAnswers(answers)

        #expect(saved.answers == answers)
        let request = try #require(server.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://crm.test/voice/questionnaire")
        let body = try #require(request.httpBody)
        #expect(try JSONSerialization.jsonObject(with: body) as? NSDictionary == ["answers": answers] as NSDictionary)
    }

    @Test func readsTheTapChoicesAndClaudesGuessesFromPastChats() async throws {
        server.respond("""
        {"questions": ["Emoji?"], "answers": {}, "profile": null,
         "choices": {"Emoji?": {"options": ["Few emoji", "Lots of emoji"], "multi": true}}}
        """)
        server.respond("""
        {"guesses": [{"question": "Emoji?", "answer": "Almost none", "quote": "ha ok"}]}
        """)

        let voice = try await server.client().voice()
        let guesses = try await server.client().readChats()

        #expect(voice.choices?["Emoji?"] == VoiceChoices(options: ["Few emoji", "Lots of emoji"], multi: true))
        #expect(guesses == [VoiceGuess(question: "Emoji?", answer: "Almost none", quote: "ha ok")])
        #expect(server.requests.last?.httpMethod == "POST")
        #expect(server.requests.last?.url?.absoluteString == "https://crm.test/voice/read-chats")
    }

    @Test func aTapAnswerIsThePickedOptionsThenTheUsersOwnWords() {
        let options = ["Funny", "Warm", "Dry"]

        #expect(SetupModel.answer(picking: ["Dry", "Funny"], from: options, own: "and blunt") == "Funny, Dry, and blunt")
        #expect(SetupModel.answer(picking: ["Warm"], from: options, own: "  ") == "Warm")
        let mixed = SetupModel.picked("Funny, Dry, and blunt", from: options)
        #expect(mixed.options == ["Funny", "Dry"] && mixed.own == "and blunt")
        let typing = SetupModel.picked("Warm, and ", from: options)
        #expect(typing.options == ["Warm"] && typing.own == "and ")
        let own = SetupModel.picked("Short, one or two lines", from: options)
        #expect(own.options.isEmpty && own.own == "Short, one or two lines")
    }

    @MainActor @Test func continueKeepsTheTickedGuessesAndLeavesOutTheUnticked() async throws {
        let model = SetupModel(client: server.client())
        model.voice = Voice(questions: ["Emoji?", "Length?", "Opener?"], answers: ["Opener?": "A joke"])
        model.answers = ["Opener?": "A joke"]
        model.guesses = [
            SetupModel.Guess(question: "Emoji?", guessed: "Almost none", answer: "Lots", quote: ""),
            SetupModel.Guess(question: "Length?", guessed: "Short", answer: "Short", quote: "ha ok", kept: false),
        ]
        server.respond("""
        {"questions": ["Emoji?", "Length?", "Opener?"], "answers": {"Opener?": "A joke", "Emoji?": "Lots"}}
        """)

        await model.keepGuesses()

        #expect(model.answered == ["Opener?": "A joke", "Emoji?": "Lots"])
        #expect(model.guesses.map(\.changed) == [true, true])
        #expect(model.tapQuestions == ["Opener?"])
        let body = try #require(server.requests.last?.httpBody)
        #expect(try JSONSerialization.jsonObject(with: body) as? NSDictionary
            == ["answers": ["Opener?": "A joke", "Emoji?": "Lots"]] as NSDictionary)
    }
}
