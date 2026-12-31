import AgentKit
import Foundation
@testable import Lair
import LairCore
import LairMCP
import LairVoice
import Synchronization
import Testing

/// Answers each prompt with whatever `reply` sends, and remembers what it was asked.
private final class ScriptedSession: AgentSession {
    typealias Reply = @Sendable (String, AsyncThrowingStream<AgentReply, Error>.Continuation) -> Void
    private let heard = Mutex<[String]>([])
    private let current = Mutex<AsyncThrowingStream<AgentReply, Error>.Continuation?>(nil)
    private let decisions = Mutex<[String]>([])
    var prompts: [String] { heard.withLock { $0 } }
    var answers: [String] { decisions.withLock { $0 } }
    private let reply: Reply

    init(_ reply: @escaping Reply) { self.reply = reply }

    func ask(_ text: String) throws -> AgentTurn {
        heard.withLock { $0.append(text) }
        return AgentTurn { continuation in
            current.withLock { $0 = continuation }
            reply(text, continuation)
        }
    }
    func answer(_ request: ApprovalRequest, decision: ApprovalDecision) throws { decisions.withLock { $0.append("\(request.id): \(decision)") } }
    func say(_ text: String) { current.withLock { _ = $0?.yield(.text(text)) } }
    func finish() { current.withLock { $0?.finish() } }
    func interrupt() { finish() }
    func stop() { finish() }
}

@MainActor final class FakeMicrophone: VoiceInput {
    let meter = LevelMeter()
    private(set) var isOpen = false
    private(set) var isCapturing = false
    var fails = false
    /// What the next capture gives; nothing, as after a quick tap, unless set.
    var recording: [Float] = []
    var unreadable = false
    /// What a running capture holds so far.
    var captures: [Float] = []
    func open() throws {
        if fails { throw CocoaError(.featureUnsupported) }
        isOpen = true
    }
    func close() { (isOpen, isCapturing) = (false, false) }
    func startCapture() { isCapturing = true }
    func stopCapture() -> [Float] { isCapturing = false; return recording }
    func captured() throws -> [Float] {
        if unreadable { throw CocoaError(.featureUnsupported) }
        return captures
    }
}

@MainActor struct ColleagueTests {
    private let room: Room
    private let microphone = FakeMicrophone()
    private var atlas: Call { room.calls[0] }
    private var iris: Call { room.calls[1] }
    private let asker = ScriptedSession { _, _ in }

    init() {
        var config = LairConfig(agents: ["Atlas", "Iris", "Sage"].map {
            AgentConfig(id: $0.lowercased(), name: $0, kind: .acp, voice: "anna", color: "#000000")
        })
        config.listenForAnswers = false
        room = Room(config: config, microphone: microphone)
        room.connect(atlas, to: asker)
        atlas.turnID = UUID()
        atlas.state = .thinking
    }

    private func wait(until done: () -> Bool) async {
        while !done(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
    }

    private static let quick: ScriptedSession.Reply = { _, turn in
        turn.yield(.text("An hour. "))
        turn.yield(.text("Prices move."))
        turn.finish()
    }

    @Test(.timeLimit(.minutes(1))) func theAnswerGoesBackToTheOneWhoAsked() async {
        let session = ScriptedSession(Self.quick)
        room.connect(iris, to: session)
        let answer = await room.askAgent("iris", "How long should we cache prices?", from: "atlas")
        #expect(answer == "Iris answered: An hour. Prices move.")
        #expect(session.prompts.first?.contains("How long should we cache prices?") == true)
        #expect(atlas.lines.map(\.text) == ["Asked Iris: How long should we cache prices?", "Iris answered: An hour. Prices move."])
        #expect(iris.lines.first?.text == "Atlas asks: How long should we cache prices?")
        // Nothing to catch up on: the asker tells you.
        #expect(iris.state == .ready && !iris.unread && iris.unheard.isEmpty && iris.askedBy == nil)
        #expect(room.focusedID == "atlas")
    }

    @Test(.timeLimit(.minutes(1))) func anAgentAnsweringAnotherCantAskAThird() async {
        let session = ScriptedSession { _, _ in }
        room.connect(iris, to: session)
        room.connect(room.calls[2], to: ScriptedSession(Self.quick))
        let first = Task { await room.askAgent("Iris", "Well?", from: "atlas") }
        await wait { iris.turnID != nil }
        #expect(await room.askAgent("Sage", "And you?", from: "iris").contains("can't ask a third"))
        #expect(room.calls[2].lines.isEmpty)
        session.say("Fine.")
        session.finish()
        #expect(await first.value == "Iris answered: Fine.")
    }

    @Test(.timeLimit(.minutes(1))) func cuttingTheAskerOffStopsTheQuestion() async {
        room.connect(iris, to: ScriptedSession { _, _ in })
        let asking = Task { await room.askAgent("Iris", "Well?", from: "atlas") }
        await wait { iris.turnID != nil }
        room.interrupt(atlas)
        #expect(await asking.value == "The user moved on.")
        #expect(iris.state == .ready && iris.askedBy == nil && iris.turnID == nil)
    }

    @Test(.timeLimit(.minutes(1))) func hangingUpTheAskerRefusesWhatTheOtherWaitedOn() async {
        let request = ApprovalRequest(id: "r", tool: "bash", summary: "make", spoken: "run a command")
        let session = ScriptedSession { _, turn in turn.yield(.approval(request)) }
        room.connect(iris, to: session)
        let asking = Task { await room.askAgent("Iris", "Well?", from: "atlas") }
        await wait { iris.pendingApproval != nil }
        room.hangUp(atlas)
        _ = await asking.value
        #expect(session.answers == ["r: deny"] && iris.pendingApproval == nil && iris.state == .ready)
    }

    /// The asker stopped waiting and its turn is over, but the other one is still at it.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func hangingUpLaterStillStopsTheOtherOne(_ newTurn: Bool) async {
        let request = ApprovalRequest(id: "r", tool: "bash", summary: "make", spoken: "run a command")
        let session = ScriptedSession { _, turn in turn.yield(.approval(request)) }
        room.connect(iris, to: session)
        let answer = await room.askAgent("Iris", "Well?", from: "atlas", patience: .milliseconds(20))
        #expect(answer.contains("still working"))
        atlas.turnID = newTurn ? UUID() : nil
        atlas.state = .ready
        await wait { iris.pendingApproval != nil }
        room.hangUp(atlas)
        #expect(session.answers == ["r: deny"] && iris.pendingApproval == nil)
        #expect(iris.state == .ready && iris.turnID == nil && iris.askedBy == nil)
        #expect(iris.inCall)
    }

    /// Iris isn't on a call: the question opens one, to an agent that never answers.
    private func askIrisOnANewCall() async {
        room.readiness = .ready
        room.environment = [:]
        iris.agent.command = ["/bin/sleep", "60"]
        _ = await room.askAgent("Iris", "Well?", from: "atlas", patience: .milliseconds(20))
    }

    @Test(.timeLimit(.minutes(1))) func aCallOpenedToAnswerNeverHoldsTheMicrophone() async {
        await askIrisOnANewCall()
        #expect(iris.inCall && !microphone.isOpen)
        #expect(room.needsMicrophone)
        atlas.state = .offline
        #expect(!room.needsMicrophone)
        room.hangUp(iris)
    }

    /// The other side of the test above: a call you start does open it, and a question leaves it open.
    @Test(.timeLimit(.minutes(1))) func aCallYouStartOpensTheMicrophoneUntilYouHangUp() async {
        room.hangUp(atlas)
        room.readiness = .ready
        room.environment = [:]
        atlas.agent.command = ["/bin/sleep", "60"]
        room.summon(atlas)
        #expect(atlas.inCall && microphone.isOpen)
        atlas.turnID = UUID()
        await askIrisOnANewCall()
        #expect(iris.inCall && microphone.isOpen)
        room.hangUp(atlas)
        #expect(!iris.inCall && !microphone.isOpen)
    }

    /// Cutting in, or talking to it once it has answered: what you're saying isn't lost with the other call.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func hangingUpTheAskerWhileYouTalkToTheOtherKeepsIt(_ stillAnswering: Bool) async {
        await askIrisOnANewCall()
        if !stillAnswering { room.interrupt(iris) }
        room.focus(iris)
        room.pressTalk()
        #expect(iris.state == .listening)
        room.hangUp(atlas)
        #expect(iris.state == .listening && microphone.isOpen && microphone.isCapturing)
        room.hangUp(iris)
    }

    /// Giving an OK by voice isn't taking the call over.
    @Test(.timeLimit(.minutes(1))) func anOKByVoiceLeavesTheCallToTheOneThatAsked() async {
        await askIrisOnANewCall()
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        room.focus(iris)
        room.pressTalk()
        #expect(iris.state == .listening)
        room.hangUp(atlas)
        #expect(!iris.inCall && !microphone.isOpen)
    }

    /// A third call keeps the microphone open, so what you were saying to the one that ends must stop by itself.
    @Test(.timeLimit(.minutes(1))) func hangingUpTheAskerDuringAnOKByVoiceStopsRecordingButNotAnotherCall() async {
        let sage = room.calls[2]
        room.connect(sage, to: ScriptedSession { _, _ in })
        await askIrisOnANewCall()
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        room.focus(iris)
        room.pressTalk()
        #expect(iris.state == .listening && microphone.isCapturing)
        room.hangUp(atlas)
        #expect(!iris.inCall && !microphone.isCapturing)
        #expect(sage.inCall && microphone.isOpen)
        room.hangUp(sage)
    }

    @Test(.timeLimit(.minutes(1))) func aCallOpenedToAnswerEndsWithTheOneThatAsked() async {
        await askIrisOnANewCall()
        room.hangUp(atlas)
        #expect(!iris.inCall && iris.openedFor == nil && !room.needsMicrophone)
    }

    @Test(.timeLimit(.minutes(1))) func aCallYouTalkedToSinceStaysOpen() async {
        await askIrisOnANewCall()
        room.interrupt(iris)
        room.connect(iris, to: ScriptedSession(Self.quick))
        await room.converse(in: iris, prompt: "Hi", speech: 0, start: Room.clock.now)
        room.hangUp(atlas)
        #expect(iris.inCall && room.needsMicrophone)
        room.hangUp(iris)
    }

    private func beQuiet(_ calls: Call...) {
        for call in calls { call.quietSince = .now - 16 * 60 }
        room.hangUpQuietCalls()
    }

    private func hangUpAfterAQuarterOfAnHour() {
        var config = LairConfig(agents: room.calls.map(\.agent))
        config.listenForAnswers = false
        config.hangUpAfterMinutes = 15
        room.apply(config)
    }

    /// Atlas has gone quiet; Iris, on a call opened for it, is at `state`.
    private func atlasGoesQuiet(whileIrisIs state: CallState) async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        hangUpAfterAQuarterOfAnHour()
        atlas.turnID = nil
        atlas.state = .ready
        iris.state = state
        beQuiet(atlas)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [CallState.thinking, .ready]) func aQuietSpellOnlyEndsTheQuietCall(_ state: CallState) async {
        await atlasGoesQuiet(whileIrisIs: state)
        #expect(!atlas.inCall && iris.state == state && !room.needsMicrophone)
        room.hangUp(iris)
    }

    @Test(.timeLimit(.minutes(1))) func aCallOpenedToAnswerKeepsItsConversationAfterAQuietSpell() async {
        await lookAtIrisOnceItAnswered(FakeSession(resumableID: "s1"))
        hangUpAfterAQuarterOfAnHour()
        await wait { iris.conversation != nil }
        atlas.turnID = nil
        atlas.state = .ready
        beQuiet(atlas, iris)
        #expect(!atlas.inCall && !iris.inCall && iris.paused?.id == "s1")
    }

    @Test(.timeLimit(.minutes(1))) func aQuietAskerStaysUntilTheAnswerComes() async {
        let session = ScriptedSession { _, _ in }
        room.connect(iris, to: session)
        hangUpAfterAQuarterOfAnHour()
        _ = await room.askAgent("Iris", "Well?", from: "atlas", patience: .milliseconds(20))
        atlas.turnID = nil
        atlas.state = .ready
        beQuiet(atlas)
        #expect(atlas.inCall && iris.askedBy != nil)
        session.say("Two days.")
        session.finish()
        await iris.turn?.value
        // Answered, but not told yet.
        room.hangUpQuietCalls()
        #expect(atlas.inCall)
        await wait { !asker.prompts.isEmpty }
        #expect(asker.prompts.first?.contains("Two days.") == true)
        room.hangUp(atlas)
        room.hangUp(iris)
    }

    /// You stopped the other one, so there's no answer to stay open for.
    @Test(.timeLimit(.minutes(1))) func stoppingTheOtherOneDoesntKeepAQuietAskerOpen() async {
        room.connect(iris, to: ScriptedSession { _, _ in })
        hangUpAfterAQuarterOfAnHour()
        _ = await room.askAgent("Iris", "Well?", from: "atlas", patience: .milliseconds(20))
        atlas.turnID = nil
        atlas.state = .ready
        beQuiet(atlas)
        #expect(atlas.inCall)
        room.interrupt(iris)
        await iris.turn?.value
        room.hangUpQuietCalls()
        #expect(!atlas.inCall)
        room.hangUp(iris)
    }

    /// You never talked to Iris, so it still goes with Atlas when you pick that call up again and hang up.
    @Test(.timeLimit(.minutes(1))) func hangingUpAnAskerBackFromAQuietSpellEndsTheCallItOpened() async {
        await atlasGoesQuiet(whileIrisIs: .ready)
        #expect(!atlas.inCall && iris.inCall)
        room.connect(atlas, to: ScriptedSession { _, _ in })
        room.hangUp(atlas)
        #expect(!iris.inCall)
    }

    enum OKEnding: CaseIterable { case byVoice, lookAway, byClick, givenUp }

    /// With the asker gone, nothing else closes the microphone after your OK.
    @Test(.timeLimit(.minutes(1)), arguments: OKEnding.allCases) func theMicrophoneClosesAfterYourOKOnceTheAskerIsGone(_ ending: OKEnding) async throws {
        await atlasGoesQuiet(whileIrisIs: .ready)
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        if ending == .givenUp {
            room.listensForAnswers = true
            room.detectorMaker = { VoiceModels.Detector(pause: .normal) }
            let listening = try #require(room.listenForAnswer(in: iris))
            await wait { microphone.isCapturing }
            await listening.value
        } else {
            room.transcriber = { _ in "yes" }
            microphone.recording = Array(repeating: 0, count: 16_000)
            room.pressTalk()
            // Another call ending meanwhile must not close it under you.
            room.closeMicrophoneIfUnused()
            #expect(iris.state == .listening && microphone.isCapturing)
            switch ending {
            case .byVoice: room.releaseTalk()
            case .lookAway: room.focus(atlas)
            case .byClick: room.answer(iris, decision: .allowOnce)
            case .givenUp: break
            }
        }
        #expect(iris.inCall && !microphone.isOpen)
        room.hangUp(iris)
    }

    /// Reading the microphone fails, or making out the speech does: there's no voice model here.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func listeningThatFailsStopsRecording(_ unreadable: Bool) async throws {
        await atlasGoesQuiet(whileIrisIs: .ready)
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        room.listensForAnswers = true
        room.detectorMaker = { VoiceModels.Detector(pause: .normal) }
        microphone.unreadable = unreadable
        microphone.captures = Array(repeating: 0, count: 16_000)
        await (try #require(room.listenForAnswer(in: iris))).value
        #expect(iris.state == .waiting && iris.pendingApproval != nil && room.answering == nil)
        #expect(!microphone.isCapturing && !microphone.isOpen)
        room.hangUp(iris)
    }

    /// Iris has answered, on a call opened for that, and you're looking at it without having said anything.
    private func lookAtIrisOnceItAnswered(_ session: any AgentSession) async {
        await askIrisOnANewCall()
        room.interrupt(iris)
        room.connect(iris, to: session)
        room.focus(iris)
    }

    @Test(.timeLimit(.minutes(1))) func newsFromACallYouOnlyLookAtDoesntMakeItYours() async {
        await lookAtIrisOnceItAnswered(ScriptedSession(Self.quick))
        room.listensForAnswers = true
        var listens = 0
        room.listener = { _ in listens += 1 }
        room.hear(AgentTurn { Self.quick("", $0) }, from: iris)
        await iris.turn?.value
        #expect(iris.lines.contains { $0.role == .agent && $0.text.contains("Prices move.") })
        #expect(listens == 0)
        room.hangUp(atlas)
        #expect(!iris.inCall && !microphone.isOpen)
    }

    /// Its OK is still asked for by voice, as on any call.
    @Test(.timeLimit(.minutes(1))) func aCallOpenedToAnswerStillListensForAnOK() async throws {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.listensForAnswers = true
        var listens = 0
        room.listener = { _ in listens += 1 }
        try await room.ask(iris, to: ApprovalRequest(id: "r", tool: "bash", summary: "make"))
        #expect(listens == 1)
        room.hangUp(atlas)
        #expect(!iris.inCall)
    }

    enum Meanwhile: CaseIterable { case nothing, answeredAndDone, anotherRequest, newSession }

    /// Getting ready to listen takes a moment, and you can click in the panel meanwhile.
    @Test(.timeLimit(.minutes(1)), arguments: Meanwhile.allCases) func itOnlyListensForTheOKItWasGettingReadyFor(_ meanwhile: Meanwhile) async throws {
        let request = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        let session = ScriptedSession { _, turn in turn.yield(.approval(request)) }
        await lookAtIrisOnceItAnswered(session)
        room.hear(try session.ask("News"), from: iris)
        await wait { iris.state == .waiting }
        room.listensForAnswers = true
        let (ready, release) = AsyncStream<Void>.makeStream()
        room.detectorMaker = {
            for await _ in ready {}
            return VoiceModels.Detector(pause: .normal)
        }
        let listening = try #require(room.listenForAnswer(in: iris))

        switch meanwhile {
        case .nothing: break
        case .answeredAndDone:
            room.answer(iris, decision: .allowOnce)
            session.finish()
            await iris.turn?.value
            #expect(iris.state == .ready && iris.pendingApproval == nil)
        case .anotherRequest:
            room.answer(iris, decision: .allowOnce)
            iris.pendingApproval = ApprovalRequest(id: "s", tool: "bash", summary: "make install")
            iris.state = .waiting
        case .newSession:
            // Its requests can be numbered the same.
            room.connect(iris, to: ScriptedSession { _, _ in })
            iris.pendingApproval = request
            iris.state = .waiting
        }
        release.finish()
        // Still listening, it doesn't finish on its own yet.
        if meanwhile == .nothing { await wait { microphone.isCapturing } } else { await listening.value }
        #expect(microphone.isCapturing == (meanwhile == .nothing))
        room.hangUp(atlas)
        #expect(!iris.inCall && !microphone.isCapturing)
    }

    @Test(.timeLimit(.minutes(1))) func talkingWithoutAWorkingMicrophoneDoesntMakeItYours() async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        microphone.fails = true
        room.pressTalk()
        #expect(iris.state == .ready)
        room.hangUp(atlas)
        #expect(!iris.inCall)
    }

    /// Iris asked Sage by itself: what comes back isn't you talking to Iris.
    @Test(.timeLimit(.minutes(1))) func aLateAnswerFromAnotherAgentDoesntMakeItYours() async {
        let session = ScriptedSession(Self.quick), other = ScriptedSession { _, _ in }
        await lookAtIrisOnceItAnswered(session)
        room.connect(room.calls[2], to: other)
        iris.turnID = UUID()
        _ = await room.askAgent("Sage", "And you?", from: "iris", patience: .milliseconds(20))
        iris.turnID = nil
        iris.state = .ready
        other.say("Two days.")
        other.finish()
        await wait { !session.prompts.isEmpty }
        await iris.turn?.value
        room.hangUp(atlas)
        #expect(!iris.inCall)
        room.hangUp(room.calls[2])
    }

    @Test(.timeLimit(.minutes(1))) func aCallOpenedToAnswerEndsWithTheLastOneThatAsked() async {
        await askIrisOnANewCall()
        room.interrupt(iris)
        room.connect(iris, to: ScriptedSession { _, _ in })
        let sage = room.calls[2]
        room.connect(sage, to: ScriptedSession { _, _ in })
        sage.turnID = UUID()
        _ = await room.askAgent("Iris", "And now?", from: "sage", patience: .milliseconds(20))
        room.hangUp(atlas)
        #expect(iris.inCall && iris.askedBy != nil)
        room.hangUp(sage)
        #expect(!iris.inCall)
    }

    @Test func callsOpenedForEachOtherBothEnd() {
        room.connect(iris, to: ScriptedSession { _, _ in })
        (atlas.openedFor, iris.openedFor) = ("iris", "atlas")
        room.hangUp(atlas)
        #expect(!atlas.inCall && !iris.inCall)
    }

    /// Cutting off what the asker says next isn't about the question it asked before.
    @Test(.timeLimit(.minutes(1))) func cuttingOffALaterTurnLeavesTheQuestionRunning() async {
        room.connect(iris, to: ScriptedSession { _, _ in })
        _ = await room.askAgent("Iris", "Well?", from: "atlas", patience: .milliseconds(20))
        atlas.turnID = UUID()
        room.interrupt(atlas)
        #expect(iris.askedBy != nil && iris.turnID != nil)
        room.hangUp(atlas)
    }

    @Test(.timeLimit(.minutes(1))) func stoppingTheOtherOneTellsTheAsker() async {
        room.connect(iris, to: ScriptedSession { _, _ in })
        let asking = Task { await room.askAgent("Iris", "Well?", from: "atlas") }
        await wait { iris.turnID != nil }
        room.interrupt(iris)
        #expect(await asking.value == "The user stopped Iris before it answered.")
    }

    @Test(.timeLimit(.minutes(1))) func aSlowAnswerComesAsATurnOfItsOwn() async {
        let session = ScriptedSession { _, _ in }
        room.connect(iris, to: session)
        let answer = await room.askAgent("Iris", "Well?", from: "atlas", patience: .milliseconds(20))
        #expect(answer.contains("still working"))
        // The asker's turn ends; the question goes on.
        atlas.turnID = nil
        atlas.state = .ready
        #expect(iris.askedBy != nil)
        session.say("Two days.")
        session.finish()
        await wait { !asker.prompts.isEmpty }
        #expect(asker.prompts.first?.contains("Two days.") == true)
        #expect(atlas.lines.contains { $0.text == "Iris answered: Two days." })
        asker.finish()
    }

    @Test(.timeLimit(.minutes(1))) func anOKForTheOtherOneBringsYouBack() async {
        let session = ScriptedSession { _, _ in }
        room.connect(iris, to: session)
        let asking = Task { await room.askAgent("Iris", "Well?", from: "atlas") }
        await wait { iris.turnID != nil }
        iris.focusBackTo = "atlas"
        room.focus(iris)
        session.say("Fine.")
        session.finish()
        _ = await asking.value
        #expect(room.focusedID == "atlas")
    }

    @Test func whoCantBeAskedIsSaid() async {
        room.connect(iris, to: ScriptedSession(Self.quick))
        iris.state = .thinking
        #expect(await room.askAgent("Iris", "Well?", from: "atlas").contains("busy"))
        iris.state = .ready
        iris.atKeyboard = "x"
        #expect(await room.askAgent("Iris", "Well?", from: "atlas").contains("keyboard"))
        iris.atKeyboard = nil
        iris.agent.askable = false
        #expect(await room.askAgent("Iris", "Well?", from: "atlas") == "You can't ask Iris. You can ask: Sage.")
        #expect(await room.askAgent("Atlas", "Well?", from: "atlas").hasPrefix("You can't ask Atlas"))
        iris.agent.askable = nil
        room.agentsAskEachOther = false
        #expect(await room.askAgent("Iris", "Well?", from: "atlas").contains("turned off"))
        room.agentsAskEachOther = true
        atlas.turnID = nil
        #expect(await room.askAgent("Iris", "Well?", from: "atlas").contains("only ask while"))
        #expect(iris.lines.isEmpty)
    }

    /// Only the tool's exact name: a command that merely mentions it still needs your OK.
    @Test func onlyLairsOwnToolGoesWithoutAnOK() async throws {
        let session = FakeSession()
        room.connect(atlas, to: session)
        atlas.turnID = UUID()
        try await room.ask(atlas, to: ApprovalRequest(id: "tool", tool: "mcp__laircall__ask_agent", summary: "x"))
        #expect(session.answers == ["tool: allowOnce"] && atlas.pendingApproval == nil)
        for (id, title) in [("a", "$ mcp__laircall__ask_agent --name Iris; rm -rf ."), ("b", "ask_agent"), ("c", "execute")] {
            try await room.ask(atlas, to: ApprovalRequest(id: id, tool: title, summary: title))
            #expect(atlas.pendingApproval?.id == id)
            atlas.pendingApproval = nil
        }
        #expect(session.answers.count == 1)
    }

    /// However you word it, you stay with the agent you're talking to when it can ask by itself.
    @Test func askingStaysWithTheOneYoureTalkingTo() {
        let link = CallLink()
        link.url = URL(string: "http://127.0.0.1:1/mcp")
        room.callLink = link
        _ = link.access(for: "atlas", to: [.askAgent])
        for words in ["Ask Iris how she is", "Atlas, ask Iris how she is", "Tu peux demander à Iris comment elle va"] {
            #expect(!room.pass(words, from: atlas, speech: 0, start: Room.clock.now), "\(words)")
        }
        #expect(room.focusedID == "atlas" && iris.lines.isEmpty)
        // Sage isn't on a call yet: it's given the tool when it is, so it asks too.
        #expect(!room.pass("Sage, ask Iris how she is", from: atlas, speech: 0, start: Room.clock.now))
    }

    enum Reason: CaseIterable { case noTool, hermes, turnedOff, notAskable }

    @Test(.timeLimit(.minutes(1)), arguments: Reason.allCases) func anAgentThatCantAskHandsYouOver(_ reason: Reason) async {
        let link = CallLink()
        link.url = URL(string: "http://127.0.0.1:1/mcp")
        room.callLink = link
        if reason != .noTool { _ = link.access(for: "atlas", to: [.askAgent]) }
        if reason == .hermes { atlas.agent.kind = .hermes }
        if reason == .turnedOff { room.agentsAskEachOther = false }
        if reason == .notAskable { iris.agent.askable = false }
        let session = ScriptedSession(Self.quick)
        room.connect(iris, to: session)
        #expect(room.pass("Ask Iris how she is", from: atlas, speech: 0, start: Room.clock.now))
        #expect(room.focusedID == "iris")
        await wait { !session.prompts.isEmpty }
        await iris.turn?.value
        #expect(iris.lines.contains { $0.role == .you && $0.text == "Ask Iris how she is" })
    }
}
