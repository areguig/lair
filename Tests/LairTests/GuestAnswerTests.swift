import LairCore
import LairMCP
import LairVoice
import Testing
@testable import Lair

/// What another agent's question gets back: your own words. What they mean is for the agent to say.
@MainActor struct GuestAnswerTests {
    private nonisolated static let answers = ["Red", "The second one", "2", "Is the second one better?"]

    private func answer(_ reply: @escaping (Room, Call) async -> Void) async -> String? {
        let room = Room(config: LairConfig(agents: []))
        let call = room.call(for: Guest(id: "g", name: "guest"))
        call.questionChoices = ["Red", "Green", "Blue"]
        return await withCheckedContinuation { continuation in
            call.question = continuation
            Task { await reply(room, call) }
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: answers) func typed(_ words: String) async {
        #expect(await answer { room, call in room.answerQuestion(of: call, with: " \(words) ") } == words)
    }

    @Test(.timeLimit(.minutes(1)), arguments: answers) func spoken(_ words: String) async {
        #expect(await answer { room, call in
            room.transcriber = { _ in words }
            await room.hearReply(in: call, from: [])
        } == words)
    }

    /// Getting ready to listen takes a moment, and you can click meanwhile.
    @Test(.timeLimit(.minutes(1))) func aClickWhileGettingReadyToListenLeavesTheMicrophoneOff() async throws {
        let microphone = FakeMicrophone()
        let room = Room(config: LairConfig(agents: []), microphone: microphone)
        room.readiness = .ready
        room.listensForAnswers = true
        let call = room.call(for: Guest(id: "g", name: "guest"))
        room.focus(call)
        let (ready, release) = AsyncStream<Void>.makeStream()
        room.detectorMaker = {
            for await _ in ready {}
            return VoiceModels.Detector(pause: .normal)
        }
        var listening: Task<Void, Never>?
        let answer = await withCheckedContinuation { continuation in
            call.question = continuation
            call.questionText = "Which one?"
            call.questionSince = .now
            call.state = .waiting
            listening = room.listenForAnswer(in: call)
            room.answerQuestion(of: call, with: "Red")
        }
        #expect(answer == "Red")
        release.finish()
        await (try #require(listening)).value
        #expect(!microphone.isOpen && !microphone.isCapturing)
    }

    /// You look at another agent while the question is being asked aloud: talk still answers it.
    @Test(.timeLimit(.minutes(1))) func talkAnswersAQuestionYouLookedAwayFrom() async {
        let atlas = AgentConfig(id: "atlas", name: "Atlas", kind: .acp, voice: "anna", color: "#000000")
        let microphone = FakeMicrophone()
        let room = Room(config: LairConfig(agents: [atlas]), microphone: microphone)
        room.readiness = .ready
        room.calls[0].state = .ready
        let guest = Guest(id: "g", name: "guest")
        let call = room.call(for: guest)
        let answer = Task { await room.guestAsks("Which one?", from: guest) }
        while call.question == nil { await Task.yield() }
        call.state = .speaking
        room.focus(room.calls[0])
        room.pressTalk()
        #expect(room.focusedID == call.id && call.state == .listening && microphone.isCapturing)
        // The question's audio ends meanwhile.
        try? await Task.sleep(for: .milliseconds(50))
        #expect(call.state == .listening)
        room.answerQuestion(of: call, with: "Red")
        #expect(await answer.value == "Red")
    }
}
