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
    func open() throws {
        if fails { throw CocoaError(.featureUnsupported) }
        isOpen = true
    }
    func close() { (isOpen, isCapturing) = (false, false) }
    func startCapture() { isCapturing = true }
    func stopCapture() -> [Float] { isCapturing = false; return recording }
    func captured() -> [Float] { [] }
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

    /// A press too short to send says nothing to it, so it's still the other agent's call.
    @Test(.timeLimit(.minutes(1))) func aQuickTapOnTalkDoesntMakeItYours() async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.pressTalk()
        #expect(iris.state == .listening)
        room.releaseTalk()
        #expect(iris.state == .ready)
        room.hangUp(atlas)
        #expect(!iris.inCall && !microphone.isOpen)
    }

    /// What you said is still being made out when the asker's call ends.
    @Test(.timeLimit(.minutes(1))) func hangingUpTheAskerRightAfterYouTalkedKeepsTheOther() async {
        let session = ScriptedSession(Self.quick)
        await lookAtIrisOnceItAnswered(session)
        let (heard, release) = AsyncStream<Void>.makeStream()
        room.transcriber = { _ in
            for await _ in heard {}
            return "Hi"
        }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        room.releaseTalk()
        room.hangUp(atlas)
        #expect(iris.inCall && microphone.isOpen)
        release.finish()
        await iris.turn?.value
        #expect(session.prompts.count == 1)
        room.hangUp(iris)
    }

    enum AskerEnds: CaseIterable { case whileYouTalk, whileMadeOut, afterwards }

    /// Noise long enough to send, but with no words in it, or that couldn't be made out: still the other agent's call.
    @Test(.timeLimit(.minutes(1)), arguments: AskerEnds.allCases, [true, false])
    func aRecordingWithoutWordsDoesntMakeItYours(_ ends: AskerEnds, _ fails: Bool) async {
        let session = ScriptedSession(Self.quick)
        await lookAtIrisOnceItAnswered(session)
        let (heard, release) = AsyncStream<Void>.makeStream()
        room.transcriber = { _ in
            for await _ in heard {}
            if fails { throw CocoaError(.featureUnsupported) }
            return ""
        }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        if ends == .whileYouTalk { room.hangUp(atlas) }
        #expect(iris.state == .listening)
        room.releaseTalk()
        if ends == .whileMadeOut { room.hangUp(atlas) }
        #expect(iris.inCall)
        release.finish()
        await iris.turn?.value
        if ends == .afterwards { room.hangUp(atlas) }
        #expect(!iris.inCall && !microphone.isOpen && session.prompts.isEmpty)
    }

    /// To hang up on Atlas you look at it first, maybe still holding talk.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func switchingAgentsSendsWhatYouSaid(_ words: Bool) async {
        let session = ScriptedSession(Self.quick)
        await lookAtIrisOnceItAnswered(session)
        room.transcriber = { _ in words ? "Hi" : "" }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        room.focus(atlas)
        #expect(iris.state == .thinking && !microphone.isCapturing)
        room.toggle(atlas)
        #expect(!atlas.inCall && iris.inCall)
        await iris.turn?.value
        #expect(session.prompts.count == (words ? 1 : 0) && iris.inCall == words && microphone.isOpen == words)
        room.hangUp(iris)
    }

    /// Half a yes isn't one.
    @Test(.timeLimit(.minutes(1))) func switchingAgentsDropsAnOKYouWereSaying() async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        room.transcriber = { _ in "yes" }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        room.focus(atlas)
        #expect(iris.state == .waiting && iris.pendingApproval != nil && !microphone.isCapturing)
        room.hangUp(iris)
    }

    @Test(.timeLimit(.minutes(1))) func aClickInTheBoxMakesItYoursAtOnce() async {
        let session = ScriptedSession(Self.quick)
        await lookAtIrisOnceItAnswered(session)
        _ = room.open(Box(title: "Two ways", choices: ["Wait"]), from: "iris")
        room.choose("Wait", in: iris)
        room.hangUp(atlas)
        #expect(iris.inCall)
        await iris.turn?.value
        #expect(session.prompts.count == 1)
        room.hangUp(iris)
    }

    /// The click cuts off what you said before it was made out; that one ending must not take the click with it.
    @Test(.timeLimit(.minutes(1))) func aClickInTheBoxReplacesWhatYouSaid() async {
        let session = ScriptedSession(Self.quick)
        await lookAtIrisOnceItAnswered(session)
        _ = room.open(Box(title: "Two ways", choices: ["Wait"]), from: "iris")
        let (heard, release) = AsyncStream<Void>.makeStream()
        var transcribing = false
        room.transcriber = { _ in
            transcribing = true
            for await _ in heard {}
            return "Hi"
        }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        room.releaseTalk()
        await wait { transcribing }
        room.hangUp(atlas)
        let first = iris.turn
        room.choose("Wait", in: iris)
        release.finish()
        await first?.value
        await iris.turn?.value
        #expect(iris.inCall && session.prompts.count == 1 && session.prompts.first?.hasSuffix("Wait") == true)
        room.hangUp(iris)
    }

    /// Said while looking at Iris, but for the one that asked it.
    @Test(.timeLimit(.minutes(1)), arguments: ["Atlas, check the backups", "Ask Atlas to check the backups"])
    func wordsForTheAskerDontMakeTheOtherYours(_ words: String) async {
        let session = ScriptedSession(Self.quick)
        await lookAtIrisOnceItAnswered(session)
        atlas.turnID = nil
        atlas.state = .ready
        room.transcriber = { _ in words }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        room.releaseTalk()
        await wait { !asker.prompts.isEmpty }
        #expect(room.focusedID == "atlas" && iris.inCall && microphone.isOpen && session.prompts.isEmpty)
        room.hangUp(atlas)
        #expect(!iris.inCall && !microphone.isOpen)
    }

    /// The asker's call ended before Lair knew who your words were for: Iris ends unless they were for it.
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("Sage, check the backups", false), ("Ask Sage to check the backups", false),
        ("Sage, ask Iris how she is", true), ("Think harder", true),
    ], [true, false])
    func whoeverYourWordsAreForStays(_ said: (words: String, forIris: Bool), _ sageOpenedForIris: Bool) async {
        let sage = room.calls[2], session = ScriptedSession { _, _ in }
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.connect(sage, to: session)
        if sageOpenedForIris { sage.openedFor = "iris" }
        let (heard, release) = AsyncStream<Void>.makeStream()
        room.transcriber = { _ in
            for await _ in heard {}
            return said.words
        }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        room.releaseTalk()
        room.hangUp(atlas)
        #expect(iris.inCall)
        let turn = iris.turn
        release.finish()
        await turn?.value
        #expect(iris.inCall == said.forIris && iris.openedFor == nil && microphone.isOpen)
        if !said.forIris {
            await wait { !session.prompts.isEmpty || !sage.inCall }
            #expect(sage.inCall && sage.openedFor == nil && room.focusedID == "sage")
        }
        room.hangUp(iris)
        room.hangUp(sage)
    }

    /// Lair knows the words, but waits to learn whether Iris can ask by itself.
    @Test(.timeLimit(.minutes(1))) func hangingUpTheAskerBeforeLairKnowsWhoAsksWaits() async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        let sage = room.calls[2]
        room.connect(sage, to: ScriptedSession { _, _ in })
        let (known, release) = AsyncStream<Void>.makeStream()
        iris.toolsKnown = Task { for await _ in known {} }
        var heard = false
        room.transcriber = { _ in
            heard = true
            return "Ask Sage to check the backups"
        }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        room.releaseTalk()
        await wait { heard }
        try? await Task.sleep(for: .milliseconds(20))
        room.hangUp(atlas)
        #expect(iris.inCall && iris.lines.allSatisfy { $0.role != .you })
        let turn = iris.turn
        release.finish()
        await turn?.value
        #expect(!iris.inCall && sage.inCall && room.focusedID == "sage")
        room.hangUp(sage)
    }

    enum Heard: CaseIterable { case words, nothing, error }

    /// Cutting in on your own words before they're made out: the new ones decide.
    @Test(.timeLimit(.minutes(1)), arguments: Heard.allCases) func talkingAgainBeforeYouWereHeardDecides(_ heard: Heard) async {
        await lookAtIrisOnceItAnswered(ScriptedSession(Self.quick))
        let (made, release) = AsyncStream<Void>.makeStream()
        room.transcriber = { _ in
            for await _ in made {}
            if heard == .error { throw CocoaError(.featureUnsupported) }
            return heard == .words ? "Hi" : ""
        }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        room.releaseTalk()
        room.hangUp(atlas)
        let first = iris.turn
        room.pressTalk()
        #expect(iris.state == .listening)
        await first?.value
        #expect(iris.state == .listening && microphone.isOpen)
        room.releaseTalk()
        release.finish()
        await iris.turn?.value
        #expect(iris.inCall == (heard == .words) && microphone.isOpen == (heard == .words))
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

    enum Ending: CaseIterable { case tap, noWords, lookAway, okByVoice, okLookAway, okByClick }

    /// With the asker gone, nothing else closes the microphone after you.
    @Test(.timeLimit(.minutes(1)), arguments: Ending.allCases) func theMicrophoneClosesAfterYouOnceTheAskerIsGone(_ ending: Ending) async {
        await atlasGoesQuiet(whileIrisIs: .ready)
        room.transcriber = { _ in ending == .okByVoice ? "yes" : "" }
        if [.okByVoice, .okLookAway, .okByClick].contains(ending) {
            iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
            iris.state = .waiting
        }
        if ending == .okByVoice || ending == .noWords { microphone.recording = Array(repeating: 0, count: 16_000) }
        room.pressTalk()
        #expect(iris.state == .listening && microphone.isOpen)
        switch ending {
        case .tap, .noWords, .okByVoice: room.releaseTalk()
        case .lookAway, .okLookAway: room.focus(atlas)
        case .okByClick: room.answer(iris, decision: .allowOnce)
        }
        if ending == .noWords { await iris.turn?.value }
        #expect(iris.inCall && !microphone.isOpen)
        room.hangUp(iris)
    }

    /// Listening on its own for your OK hears nothing, and gives up.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func givingUpClosesTheMicrophoneUnlessAnotherCallNeedsIt(_ needed: Bool) async throws {
        await atlasGoesQuiet(whileIrisIs: .ready)
        let sage = room.calls[2]
        if needed { room.connect(sage, to: ScriptedSession { _, _ in }) }
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        room.listensForAnswers = true
        room.detectorMaker = { VoiceModels.Detector(pause: .normal) }
        let listening = try #require(room.listenForAnswer(in: iris))
        await wait { microphone.isCapturing }
        #expect(iris.state == .listening && microphone.isOpen)
        await listening.value
        #expect(iris.state == .waiting && !microphone.isCapturing && microphone.isOpen == needed)
        room.hangUp(iris)
        room.hangUp(sage)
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
        await wait { iris.state == .waiting && iris.replay == nil }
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
        if meanwhile == .nothing { await wait { microphone.isCapturing } } else { await listening.value }
        #expect(microphone.isCapturing == (meanwhile == .nothing))
        room.hangUp(atlas)
        #expect(!iris.inCall && !microphone.isCapturing)
    }

    /// Atlas was listening hands-free; its task hasn't woken up yet when you record for Iris and move on.
    @Test(.timeLimit(.minutes(1))) func talkSendsAfterYouLeaveAHandsFreeListen() async throws {
        let session = ScriptedSession(Self.quick)
        room.readiness = .ready
        room.connect(iris, to: session)
        atlas.turnID = nil
        atlas.state = .ready
        room.listensForAnswers = true
        room.detectorMaker = { VoiceModels.Detector(pause: .normal) }
        let listening = try #require(room.listenForAnswer(in: atlas))
        await wait { microphone.isCapturing }
        room.transcriber = { _ in "Check the backups" }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.focus(iris)
        #expect(room.answering == nil && atlas.state == .ready && !microphone.isCapturing)
        room.pressTalk()
        room.focus(room.calls[2])
        await iris.turn?.value
        #expect(session.prompts.count == 1 && session.prompts.first?.contains("Check the backups") == true)
        await listening.value
        room.hangUp(iris)
        room.hangUp(atlas)
    }

    /// Another call's hands-free state neither stops your recording from being sent nor gets cleared with it.
    @Test(.timeLimit(.minutes(1))) func sendingARecordingLeavesAnotherCallsListenAlone() async {
        await lookAtIrisOnceItAnswered(ScriptedSession(Self.quick))
        room.transcriber = { _ in "Check the backups" }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        room.answering = .init(callID: atlas.id, since: .now)
        room.focus(atlas)
        #expect(iris.state == .thinking && room.answering?.callID == atlas.id)
        await iris.turn?.value
        room.hangUp(iris)
    }

    /// You leave and come back before the first listen wakes up: it leaves the second one alone.
    @Test(.timeLimit(.minutes(1))) func anOldListenLeavesTheNewOneAlone() async throws {
        room.readiness = .ready
        room.connect(iris, to: ScriptedSession { _, _ in })
        atlas.turnID = nil
        atlas.state = .ready
        room.listensForAnswers = true
        room.detectorMaker = { VoiceModels.Detector(pause: .normal) }
        let first = try #require(room.listenForAnswer(in: atlas))
        await wait { microphone.isCapturing }
        room.focus(iris)
        room.focus(atlas)
        let second = try #require(room.listenForAnswer(in: atlas))
        await wait { microphone.isCapturing }
        await first.value
        #expect(microphone.isCapturing && atlas.state == .listening && room.answering?.callID == atlas.id)
        room.hangUp(atlas)
        #expect(room.answering == nil && !microphone.isCapturing)
        await second.value
        room.hangUp(iris)
    }

    /// News queued before the OK is still said after your click, ahead of what the turn says next.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func clickingAnOKLetsTheNewsFinish(_ saysMore: Bool) async throws {
        let request = ApprovalRequest(id: "r", tool: "bash", summary: "make", spoken: "run a command")
        let session = ScriptedSession { _, turn in turn.yield(.approval(request)) }
        await lookAtIrisOnceItAnswered(session)
        // Yours, so it would listen for your reply once its turn is over.
        iris.openedFor = nil
        var made: [String] = [], held = false
        room.synthesizer = {
            made.append($0)
            return []
        }
        let (audio, finish) = AsyncStream<Void>.makeStream()
        room.playback = {
            guard self.iris.replaying else { return }
            held = true
            for await _ in audio {}
        }
        room.focus(atlas)
        room.hear(try session.ask("News"), from: iris)
        await wait { iris.state == .waiting }
        iris.unheard = ["Done.", "All of it."]
        iris.unheard.append(room.phrase(room.question(for: request, in: iris), in: iris))
        iris.questionSpoken = iris.unheard.last
        room.listensForAnswers = true
        var listens = 0
        room.listener = { _ in listens += 1 }
        room.focus(iris)
        await wait { held }
        room.speaking = "Done."
        let replay = iris.replay
        room.answer(iris, decision: .allowOnce)
        #expect(room.speaking == "Done." && iris.replay != nil)
        if saysMore { session.say("Building now. ") }
        try await Task.sleep(for: .milliseconds(20))
        #expect(made == ["Done."])
        finish.finish()
        await replay?.value
        let expected = ["Done.", "All of it."] + (saysMore ? ["Building now."] : [])
        await wait { made.count == expected.count }
        #expect(made == expected && listens == 0 && iris.turnID != nil)
        #expect(iris.state == (saysMore ? .speaking : .thinking))
        room.hangUp(iris)
    }

    /// You're back on Iris, which is about to ask for the OK you missed, and you click it.
    @Test(.timeLimit(.minutes(1))) func anOKClickedBeforeItsHeardIsntAskedFor() async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.focus(atlas)
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        iris.unheard = ["Can I run make?"]
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var making = false
        room.synthesizer = { _ in
            making = true
            for await _ in audio {}
            return []
        }
        room.focus(iris)
        await wait { making }
        let replay = iris.replay
        room.answer(iris, decision: .allowOnce)
        finish.finish()
        await replay?.value
        #expect(iris.state == .thinking)
        room.hangUp(iris)
    }

    /// You press talk before the OK you missed is asked for, and say nothing.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func anOKIsStillAskedForAfterTalkingWithoutWords(_ quickTap: Bool) async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.focus(atlas)
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        iris.unheard = ["Can I run make?"]
        room.transcriber = { _ in "" }
        microphone.recording = quickTap ? [] : Array(repeating: 0, count: 16_000)
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var made: [String] = []
        room.synthesizer = {
            made.append($0)
            for await _ in audio {}
            return []
        }
        room.focus(iris)
        await wait { made.count == 1 }
        room.pressTalk()
        room.releaseTalk()
        finish.finish()
        await wait { made.count == 2 && iris.replay == nil }
        #expect(made == ["Can I run make?", "Can I run make?"] && iris.state == .waiting && iris.unheard.isEmpty)
        room.hangUp(iris)
    }

    /// What you missed goes on if you said nothing, and stops once you did, even to another agent.
    @Test(.timeLimit(.minutes(1)), arguments: ["", "Atlas, check the backups"]) func whatYouMissedGoesOnUnlessYouSpoke(_ words: String) async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.focus(atlas)
        iris.unheard = ["One."]
        room.transcriber = { _ in words }
        microphone.recording = Array(repeating: 0, count: 16_000)
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var made: [String] = []
        room.synthesizer = {
            made.append($0)
            for await _ in audio {}
            return []
        }
        room.focus(iris)
        await wait { made.count == 1 }
        room.pressTalk()
        room.releaseTalk()
        let turn = iris.turn
        finish.finish()
        await turn?.value
        await iris.replay?.value
        #expect(made.count(where: { $0 == "One." }) == (words.isEmpty ? 2 : 1) && iris.unheard.isEmpty)
        #expect(room.focusedID == (words.isEmpty ? iris.id : atlas.id))
        room.hangUp(iris)
    }

    enum CutOff: CaseIterable { case answered, quickTap, lookedAway }

    /// Talk works while a missed question is being heard, and one you cut off without a word is asked again.
    @Test(.timeLimit(.minutes(1)), arguments: CutOff.allCases) func talkingOverAMissedOKAnswersIt(_ cutOff: CutOff) async {
        let session = ScriptedSession { _, _ in }
        await lookAtIrisOnceItAnswered(session)
        room.focus(atlas)
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        iris.unheard = ["Can I run make?"]
        // Another one waits too: talk is for the one you're hearing.
        room.calls[2].state = .waiting
        room.transcriber = { _ in "yes" }
        microphone.recording = cutOff == .quickTap ? [] : Array(repeating: 0, count: 16_000)
        var made = 0, playing = 0
        room.synthesizer = { _ in
            made += 1
            return []
        }
        let (audio, finish) = AsyncStream<Void>.makeStream()
        room.playback = {
            guard self.iris.replaying else { return }
            playing += 1
            for await _ in audio {}
        }
        room.focus(iris)
        await wait { playing == 1 }
        room.speaking = "Can I run make?"
        if cutOff == .lookedAway {
            room.focus(atlas)
            room.focus(iris)
        } else {
            room.pressTalk()
            #expect(room.focusedID == iris.id && iris.state == .listening && microphone.isCapturing)
            room.releaseTalk()
        }
        #expect(room.speaking == nil && !microphone.isCapturing)
        if cutOff == .answered { await wait { !session.answers.isEmpty } } else { await wait { playing == 2 } }
        finish.finish()
        await iris.replay?.value
        #expect(made == (cutOff == .answered ? 1 : 2) && iris.unheard.isEmpty)
        #expect(session.answers == (cutOff == .answered ? ["r: allowOnce"] : []))
        room.hangUp(iris)
    }

    enum CatchUpEnd: CaseIterable { case boxAnswer, boxAnswerBeforeItsHeard, interrupted, hungUp, hungUpWhileAsking, clickedOK }

    /// Whatever ends what it's catching you up on or asking, its voice stops there and the rest is never made.
    @Test(.timeLimit(.minutes(1)), arguments: CatchUpEnd.allCases) func whatEndsACatchUpStopsItsVoice(_ ending: CatchUpEnd) async {
        let session = ScriptedSession { _, _ in }
        await lookAtIrisOnceItAnswered(session)
        _ = room.open(Box(title: "Two ways", choices: ["Wait"]), from: "iris")
        room.focus(atlas)
        iris.unheard = ["One.", "Two."]
        let asking = ending == .hungUpWhileAsking || ending == .clickedOK
        if asking {
            iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
            iris.state = .waiting
        }
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var made: [String] = [], playing = false
        room.synthesizer = {
            made.append($0)
            if ending == .boxAnswerBeforeItsHeard { for await _ in audio {} }
            return []
        }
        room.playback = {
            guard self.iris.replaying else { return }
            playing = true
            for await _ in audio {}
        }
        room.focus(iris)
        await wait { ending == .boxAnswerBeforeItsHeard ? !made.isEmpty : playing }
        #expect(iris.state == (asking ? .waiting : ending == .boxAnswerBeforeItsHeard ? .ready : .speaking))
        room.speaking = "One."
        let replay = iris.replay
        switch ending {
        case .boxAnswer, .boxAnswerBeforeItsHeard: room.choose("Wait", in: iris)
        case .interrupted: room.interrupt(iris)
        case .hungUp, .hungUpWhileAsking: room.hangUp(iris)
        case .clickedOK: room.answer(iris, decision: .allowOnce)
        }
        #expect(iris.replay == nil && room.speaking == nil)
        finish.finish()
        await replay?.value
        let expected: CallState = switch ending {
        case .boxAnswer, .boxAnswerBeforeItsHeard, .clickedOK: .thinking
        case .interrupted: .ready
        case .hungUp, .hungUpWhileAsking: .offline
        }
        #expect(made == ["One."] && iris.state == expected)
        // Cut off without an answer, it can still go on.
        #expect(iris.unheard == (ending == .interrupted ? ["One.", "Two."] : []))
        room.hangUp(iris)
    }

    enum BeforeTheQuestion: CaseIterable { case nothing, clicked, talked, lookedAway }

    /// The question is ready while the sentence before it still plays: a click drops only the question.
    @Test(.timeLimit(.minutes(1)), arguments: BeforeTheQuestion.allCases) func anOKClickedDuringTheSentenceBeforeIsntAskedFor(_ meanwhile: BeforeTheQuestion) async {
        let request = ApprovalRequest(id: "r", tool: "bash", summary: "make", spoken: "run a command")
        let session = ScriptedSession { _, turn in
            turn.yield(.text("I looked. "))
            turn.yield(.approval(request))
        }
        await lookAtIrisOnceItAnswered(session)
        room.transcriber = { _ in "Build it" }
        var made = 0, waits = 0
        room.synthesizer = { _ in
            made += 1
            return []
        }
        let (sentence, finish) = AsyncStream<Void>.makeStream()
        let (question, finishQuestion) = AsyncStream<Void>.makeStream()
        room.playback = {
            waits += 1
            for await _ in self.iris.replaying ? question : sentence {}
        }
        iris.turn = Task { await room.reply(in: iris, to: []) }
        await wait { made == 2 && waits == 1 }
        room.speaking = "I looked."
        let replay = iris.replay
        #expect(iris.state == .waiting && !iris.replaying)
        switch meanwhile {
        case .nothing: break
        case .clicked: room.answer(iris, decision: .allowOnce)
        case .talked: room.pressTalk()
        case .lookedAway: room.focus(atlas)
        }
        // Talking or looking away cuts off the sentence too.
        #expect(room.speaking == (meanwhile == .nothing || meanwhile == .clicked ? "I looked." : nil))
        finish.finish()
        if meanwhile == .nothing {
            await wait { iris.replaying }
            room.answer(iris, decision: .allowOnce)
            #expect(room.speaking == nil)
        }
        finishQuestion.finish()
        await replay?.value
        let answered = meanwhile == .nothing || meanwhile == .clicked
        #expect(waits == (meanwhile == .nothing ? 2 : 1) && !iris.replaying)
        #expect(iris.state == (answered ? .thinking : meanwhile == .talked ? .listening : .waiting))
        #expect(session.answers == (answered ? ["r: allowOnce"] : []))
        room.hangUp(iris)
    }

    /// The sentence before the OK goes on after your click, but not once you look away or hang up.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func theSentenceBeforeAnOKStopsWhenYouGo(_ hangUp: Bool) async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        iris.turnID = UUID()
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        room.speaking = "I looked."
        room.answer(iris, decision: .allowOnce)
        #expect(iris.state == .thinking && room.speaking == "I looked.")
        if hangUp { room.hangUp(iris) } else { room.focus(atlas) }
        #expect(room.speaking == nil && iris.state == (hangUp ? .offline : .thinking))
        room.hangUp(iris)
    }

    /// Its turn asks for an OK, and you answer before the question's audio is ready.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func answeringBeforeAnOKIsHeardKeepsYourAnswer(_ lookAway: Bool) async {
        let request = ApprovalRequest(id: "r", tool: "bash", summary: "make", spoken: "run a command")
        let session = ScriptedSession { _, turn in
            turn.yield(.text("I looked. "))
            turn.yield(.approval(request))
        }
        await lookAtIrisOnceItAnswered(session)
        room.transcriber = { _ in "Build it" }
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var made: [String] = []
        room.synthesizer = {
            made.append($0)
            if made.count > 1 { for await _ in audio {} }
            return []
        }
        iris.turn = Task { await room.reply(in: iris, to: []) }
        await wait { made.count == 2 }
        let question = iris.replay
        if lookAway { room.focus(atlas) }
        room.transcriber = { _ in "yes" }
        microphone.recording = Array(repeating: 0, count: 16_000)
        room.pressTalk()
        finish.finish()
        await question?.value
        try? await Task.sleep(for: .milliseconds(20))
        #expect(room.focusedID == iris.id && iris.state == .listening && microphone.isCapturing)
        room.releaseTalk()
        #expect(!microphone.isCapturing)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(session.answers == ["r: allowOnce"] && iris.pendingApproval == nil)
        room.hangUp(iris)
    }

    /// You cut in while the words before its request are being made.
    @Test(.timeLimit(.minutes(1))) func aTurnYouCutOffDoesntAskForAnOK() async {
        let request = ApprovalRequest(id: "r", tool: "bash", summary: "make", spoken: "run a command")
        await lookAtIrisOnceItAnswered(ScriptedSession { _, turn in
            turn.yield(.text("I looked"))
            turn.yield(.approval(request))
        })
        room.transcriber = { _ in "Build it" }
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var making = false
        room.synthesizer = { _ in
            making = true
            for await _ in audio {}
            return []
        }
        iris.state = .thinking
        let turn = Task { await room.reply(in: iris, to: []) }
        iris.turn = turn
        await wait { making }
        room.pressTalk()
        finish.finish()
        await turn.value
        #expect(iris.pendingApproval == nil && iris.state == .listening && microphone.isCapturing)
        room.hangUp(iris)
    }

    /// Lair didn't get a yes or a no and says so; you can answer over that too.
    @Test(.timeLimit(.minutes(1))) func anUnclearAnswerCanBeGivenAgainRightAway() async {
        let session = ScriptedSession { _, _ in }
        await lookAtIrisOnceItAnswered(session)
        iris.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        iris.state = .waiting
        var heard = "Hmm"
        room.transcriber = { _ in heard }
        microphone.recording = Array(repeating: 0, count: 16_000)
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var making = false
        room.synthesizer = { _ in
            making = true
            for await _ in audio {}
            return []
        }
        room.pressTalk()
        room.releaseTalk()
        await wait { making }
        let replay = iris.replay
        heard = "yes"
        room.pressTalk()
        finish.finish()
        await replay?.value
        #expect(iris.state == .listening && microphone.isCapturing)
        room.releaseTalk()
        await wait { !session.answers.isEmpty }
        #expect(session.answers == ["r: allowOnce"] && iris.unheard.isEmpty)
        room.hangUp(iris)
    }

    /// What you missed is said again from the sentence you cut off, unless you said something.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func aSentenceYouCutOffIsSaidAgainUnlessYouSpoke(_ quickTap: Bool) async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.focus(atlas)
        iris.unheard = ["One.", "Two."]
        room.transcriber = { _ in "Build it" }
        microphone.recording = quickTap ? [] : Array(repeating: 0, count: 16_000)
        var made: [String] = [], playing = 0
        room.synthesizer = {
            made.append($0)
            return []
        }
        let (audio, finish) = AsyncStream<Void>.makeStream()
        room.playback = {
            guard self.iris.replaying else { return }
            playing += 1
            for await _ in audio {}
        }
        room.focus(iris)
        await wait { playing == 1 }
        #expect(iris.state == .speaking)
        room.pressTalk()
        room.releaseTalk()
        if quickTap { await wait { playing == 2 } } else { await wait { iris.turnID != nil } }
        finish.finish()
        await iris.replay?.value
        #expect(made == (quickTap ? ["One.", "One.", "Two."] : ["One."]) && iris.unheard.isEmpty)
        room.hangUp(iris)
    }

    /// Going silent and looking away and back clears what's being said, while its audio is still being made.
    @Test(.timeLimit(.minutes(1))) func goingSilentDropsWhatYouMissed() async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.focus(atlas)
        iris.unheard = ["One."]
        let (audio, finish) = AsyncStream<Void>.makeStream()
        var making = false
        room.synthesizer = { _ in
            making = true
            for await _ in audio {}
            return []
        }
        room.focus(iris)
        await wait { making }
        let replay = iris.replay
        room.setSilent(true)
        room.focus(atlas)
        room.focus(iris)
        finish.finish()
        await replay?.value
        #expect(iris.unheard.isEmpty && iris.replay == nil && iris.state == .ready)
        room.hangUp(iris)
    }

    @Test(.timeLimit(.minutes(1))) func whatItSaysDoesntTakeOverYourRecording() async throws {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.synthesizer = { _ in
            room.pressTalk()
            return []
        }
        #expect(try await !room.say("Hello.", in: iris))
        #expect(iris.state == .listening)
        room.hangUp(iris)
    }

    /// Looking away in the middle keeps the rest, in order.
    @Test(.timeLimit(.minutes(1))) func whatYouMissedIsKeptWhenYouLookAwayAgain() async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        room.focus(atlas)
        iris.unheard = ["One.", "Two."]
        room.synthesizer = { _ in
            room.focus(atlas)
            return []
        }
        room.focus(iris)
        await iris.replay?.value
        #expect(iris.unheard == ["One.", "Two."])
        room.hangUp(iris)
    }

    /// Only the call you're looking at listens once it has caught you up.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func catchingUpListensOnlyIfYoureStillThere(_ lookAway: Bool) async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        iris.openedFor = nil
        room.focus(atlas)
        iris.unheard = ["One."]
        room.listensForAnswers = true
        var listens = 0
        room.listener = { _ in listens += 1 }
        room.synthesizer = { _ in
            if lookAway { room.focus(atlas) }
            return []
        }
        room.focus(iris)
        await iris.replay?.value
        #expect(listens == (lookAway ? 0 : 1) && iris.unheard == (lookAway ? ["One."] : []))
        room.hangUp(iris)
    }

    /// It's only at work if a turn is running; what you missed can be heard between turns.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func lookingAwayWhileItSpeaksLeavesItAsItWas(_ midTurn: Bool) async {
        await lookAtIrisOnceItAnswered(ScriptedSession { _, _ in })
        iris.turnID = midTurn ? UUID() : nil
        iris.state = .speaking
        room.focus(atlas)
        #expect(iris.state == (midTurn ? .thinking : .ready))
        room.hangUp(iris)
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
