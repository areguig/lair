import LairCore
import LairMCP
import Testing
@testable import Lair

/// What another agent's question gets back: the choice you picked, or your own words.
@MainActor struct GuestAnswerTests {
    private nonisolated static let answers = [
        ("I'd go with the second one, please.", "Green"), ("Red", "Red"), ("Is the second one better?", "Is the second one better?"),
        ("Is the second one better", "Is the second one better"), ("I see three choices", "I see three choices"),
    ]

    private func answer(_ reply: @escaping (Room, Call) async -> Void) async -> String? {
        let room = Room(config: LairConfig(agents: []))
        let call = room.call(for: Guest(id: "g", name: "guest"))
        call.questionChoices = ["Red", "Green", "Blue"]
        return await withCheckedContinuation { continuation in
            call.question = continuation
            Task { await reply(room, call) }
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: answers) func typed(_ words: String, _ expected: String) async {
        #expect(await answer { room, call in room.answerQuestion(of: call, with: words) } == expected)
    }

    @Test(.timeLimit(.minutes(1)), arguments: answers) func spoken(_ words: String, _ expected: String) async {
        #expect(await answer { room, call in
            room.transcriber = { _ in words }
            await room.hearReply(in: call, from: [])
        } == expected)
    }
}
