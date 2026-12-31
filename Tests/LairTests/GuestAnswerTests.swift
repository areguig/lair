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

    enum Reply: CaseIterable { case spoken, clicked }

    /// The question's audio is still being made when you answer, the first time it's asked or once you're back.
    @Test(.timeLimit(.minutes(1)), arguments: Reply.allCases, [true, false])
    func answeringBeforeTheQuestionIsHeardKeepsYourAnswer(_ reply: Reply, _ lookedAway: Bool) async {
        let atlas = AgentConfig(id: "atlas", name: "Atlas", kind: .acp, voice: "anna", color: "#000000")
        let microphone = FakeMicrophone()
        let room = Room(config: LairConfig(agents: [atlas]), microphone: microphone)
        room.readiness = .ready
        room.calls[0].state = .ready
        room.listensForAnswers = true
        var listens = 0
        room.listener = { _ in listens += 1 }
        room.transcriber = { _ in "Red" }
        microphone.recording = Array(repeating: 0, count: 16_000)
        var made = 0
        var (audio, finish) = AsyncStream<Void>.makeStream()
        room.synthesizer = { _ in
            made += 1
            for await _ in audio {}
            return []
        }
        let guest = Guest(id: "g", name: "guest")
        let call = room.call(for: guest)
        let answer = Task { await room.guestAsks("Which one?", from: guest) }
        while made == 0, !Task.isCancelled { await Task.yield() }
        if lookedAway {
            room.focus(room.calls[0])
            finish.finish()
            while call.unheard.isEmpty, !Task.isCancelled { await Task.yield() }
            (audio, finish) = AsyncStream<Void>.makeStream()
            try? await Task.sleep(for: .milliseconds(20))
            listens = 0
        }
        switch reply {
        case .spoken: room.pressTalk()
        case .clicked:
            room.focus(call)
            room.answerQuestion(of: call, with: "Red")
        }
        finish.finish()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(call.state == (reply == .spoken ? .listening : .ready) && listens == 0)
        room.releaseTalk()
        #expect(!microphone.isCapturing)
        // Lets the guest go if the answer was lost.
        try? await Task.sleep(for: .milliseconds(50))
        room.skipQuestion(of: call)
        #expect(await answer.value == "Red")
    }

    enum Unsaid: CaseIterable { case quickTap, noWords, lookedAwayMeanwhile }

    /// You pressed talk before hearing it all, but said nothing: what's left is still asked, and only that.
    @Test(.timeLimit(.minutes(1)), arguments: Unsaid.allCases, [true, false])
    func talkingWithoutWordsStillAsksTheQuestion(_ unsaid: Unsaid, _ newsFirst: Bool) async {
        let atlas = AgentConfig(id: "atlas", name: "Atlas", kind: .acp, voice: "anna", color: "#000000")
        let microphone = FakeMicrophone()
        let room = Room(config: LairConfig(agents: [atlas]), microphone: microphone)
        room.readiness = .ready
        room.listensForAnswers = true
        var listens = 0
        room.listener = { _ in listens += 1 }
        let (words, transcribed) = AsyncStream<Void>.makeStream()
        room.transcriber = { _ in
            for await _ in words {}
            return ""
        }
        if unsaid != .quickTap { microphone.recording = Array(repeating: 0, count: 16_000) }
        let guest = Guest(id: "g", name: "guest")
        let call = room.call(for: guest)
        room.focus(room.calls[0])
        if newsFirst { call.unheard = ["Done."] }
        var made: [String] = []
        let (audio, finish) = AsyncStream<Void>.makeStream()
        // The question is held until you've let go; the news before it is heard.
        room.synthesizer = {
            made.append($0)
            if $0 != "Done." { for await _ in audio {} }
            return []
        }
        let answer = Task { await room.guestAsks("Which one?", from: guest) }
        while made.last?.contains("Which one?") != true, !Task.isCancelled { await Task.yield() }
        room.pressTalk()
        #expect(call.state == .listening)
        room.releaseTalk()
        if unsaid == .lookedAwayMeanwhile {
            room.focus(room.calls[0])
            room.focus(call)
        }
        transcribed.finish()
        finish.finish()
        while listens == 0, !Task.isCancelled { await Task.yield() }
        #expect(made.filter { $0.contains("Which one?") }.count == 2 && made.count(where: { $0 == "Done." }) == (newsFirst ? 1 : 0))
        #expect(call.state == .waiting && call.unheard.isEmpty && listens == 1 && !microphone.isCapturing)
        room.answerQuestion(of: call, with: "Red")
        #expect(await answer.value == "Red")
    }

    /// News you missed comes first, then the question, and talking stops both.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func aQuestionFollowsWhatYouMissed(_ talk: Bool) async {
        let atlas = AgentConfig(id: "atlas", name: "Atlas", kind: .acp, voice: "anna", color: "#000000")
        let microphone = FakeMicrophone()
        let room = Room(config: LairConfig(agents: [atlas]), microphone: microphone)
        room.readiness = .ready
        room.listensForAnswers = true
        let guest = Guest(id: "g", name: "guest")
        let call = room.call(for: guest)
        room.focus(room.calls[0])
        call.unheard = ["Done."]
        var made: [String] = [], listens: [Int] = []
        room.listener = { _ in listens.append(made.count) }
        let (audio, finish) = AsyncStream<Void>.makeStream()
        room.synthesizer = {
            made.append($0)
            for await _ in audio {}
            return []
        }
        let answer = Task { await room.guestAsks("Which one?", from: guest) }
        while made.isEmpty, !Task.isCancelled { await Task.yield() }
        let replay = call.replay
        if talk { room.pressTalk() }
        finish.finish()
        await replay?.value
        #expect(made.first == "Done." && made.count == (talk ? 1 : 2) && listens == (talk ? [] : [2]))
        #expect(call.state == (talk ? .listening : .waiting) && microphone.isCapturing == talk)
        room.answerQuestion(of: call, with: "Red")
        #expect(await answer.value == "Red")
    }

    /// The news queued before the question is still said when you click the answer; the question isn't.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func aClickedAnswerLetsTheNewsFinish(_ playing: Bool) async {
        let atlas = AgentConfig(id: "atlas", name: "Atlas", kind: .acp, voice: "anna", color: "#000000")
        let microphone = FakeMicrophone()
        let room = Room(config: LairConfig(agents: [atlas]), microphone: microphone)
        room.readiness = .ready
        room.listensForAnswers = true
        var listens = 0
        room.listener = { _ in listens += 1 }
        let guest = Guest(id: "g", name: "guest")
        let call = room.call(for: guest)
        room.focus(room.calls[0])
        call.unheard = ["Done."]
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var made: [String] = [], held = false
        room.synthesizer = {
            made.append($0)
            if !playing { for await _ in audio {} }
            return []
        }
        room.playback = {
            guard call.replaying else { return }
            held = true
            for await _ in audio {}
        }
        let answer = Task { await room.guestAsks("Which one?", from: guest) }
        while playing ? !held : made.isEmpty, !Task.isCancelled { await Task.yield() }
        room.speaking = "Done."
        let replay = call.replay
        room.answerQuestion(of: call, with: "Red")
        #expect(room.speaking == "Done." && call.replay != nil)
        finish.finish()
        await replay?.value
        #expect(await answer.value == "Red")
        #expect(made == ["Done."] && call.unheard.isEmpty && call.state == .ready)
        #expect(listens == 0 && !microphone.isCapturing)
    }

    /// It leaves, or you dismiss it, while it's asking or catching you up: its voice goes with it.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false], [true, false]) func aGuestThatGoesStopsTalking(_ dismissed: Bool, _ asking: Bool) async {
        let atlas = AgentConfig(id: "atlas", name: "Atlas", kind: .acp, voice: "anna", color: "#000000")
        let room = Room(config: LairConfig(agents: [atlas]), microphone: FakeMicrophone())
        room.readiness = .ready
        let guest = Guest(id: "g", name: "guest")
        let call = room.call(for: guest)
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var made = 0, playing = false
        room.synthesizer = { _ in
            made += 1
            return []
        }
        room.playback = {
            guard call.replaying else { return }
            playing = true
            for await _ in audio {}
        }
        call.unheard = ["Done.", "All of it."]
        let answer = asking ? Task { await room.guestAsks("Which one?", from: guest) } : nil
        if !asking { room.focus(call) }
        while !playing, !Task.isCancelled { await Task.yield() }
        room.speaking = "Done."
        let replay = call.replay
        if dismissed { room.dismiss(call) } else { room.guestLeft(guest) }
        #expect(call.replay == nil && call.unheard.isEmpty && room.speaking == nil)
        finish.finish()
        await replay?.value
        #expect(made == 1 && call.state == .offline)
        if let answer { #expect(await answer.value == nil) }
    }
}
