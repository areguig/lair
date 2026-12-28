import Foundation
@testable import Lair
import LairCore
import LairMCP
import Testing

@MainActor struct QuietCallTests {
    private func room(hangingUpAfter minutes: Int?) -> Room {
        var config = LairConfig(agents: [AgentConfig(id: "one", name: "One", kind: .acp, voice: "anna", color: "#000000")])
        config.hangUpAfterMinutes = minutes
        return Room(config: config)
    }

    /// The room's only call, open and quiet for `minutes`.
    private func call(in room: Room, quietFor minutes: Double, session: FakeSession = FakeSession()) -> Call {
        let call = room.calls[0]
        call.session = session
        call.state = .ready
        call.quietSince = .now - minutes * 60
        return call
    }

    @Test func aQuietCallHangsUpAndSaysWhy() {
        let room = room(hangingUpAfter: 15), session = FakeSession()
        let call = call(in: room, quietFor: 16, session: session)
        room.hangUpQuietCalls()
        #expect(!call.inCall && session.stopped)
        #expect(call.lines.map(\.text) == ["Hung up after 15 min of quiet. The next call starts a new conversation."])
    }

    /// `cat` stands in for the agent: it starts, and never answers.
    private func roomWithAPausedCall() async throws -> (Room, Call) {
        var agent = AgentConfig(id: "one", name: "One", kind: .acp, voice: "anna", color: "#000000")
        agent.command = ["/bin/cat"]
        var config = LairConfig(agents: [agent])
        config.hangUpAfterMinutes = 15
        let room = Room(config: config), call = room.calls[0]
        room.connect(call, to: FakeSession(resumableID: "s1"))
        while call.conversationID == nil, !Task.isCancelled { try await Task.sleep(for: .milliseconds(1)) }
        await room.run(.model("Opus"), in: call)
        call.lines.append(.init(role: .you, text: "Hi"))
        call.quietSince = .now - 16 * 60
        room.hangUpQuietCalls()
        return (room, call)
    }

    @Test(.timeLimit(.minutes(1))) func talkingAgainGoesOnWithTheConversationAndItsModel() async throws {
        let (room, call) = try await roomWithAPausedCall()
        #expect(call.pausedID == "s1" && call.lines.last?.text.contains("where you left off") == true)
        try room.start(call)
        #expect(call.inCall && call.pausedID == nil && call.model == "Opus")
        #expect(call.lines.contains { $0.text == "Hi" } && call.lines.last?.text == "Going on where you left off")
        room.hangUp(call)
    }

    @Test(.timeLimit(.minutes(1))) func hangingUpYourselfEndsTheConversation() async throws {
        let (room, call) = try await roomWithAPausedCall()
        try room.start(call)
        room.hangUp(call)
        #expect(call.pausedID == nil)
        try room.start(call)
        #expect(call.model == nil && call.lines.isEmpty)
        room.hangUp(call)
    }

    @Test(.timeLimit(.minutes(1))) func changedSettingsApplyToTheNextCall() async throws {
        let (room, call) = try await roomWithAPausedCall()
        var config = LairConfig(agents: [call.agent])
        config.agents[0].model = "Haiku"
        room.apply(config)
        #expect(call.model == nil && call.pausedID == "s1")
        config.agents[0].directory = "/tmp"
        room.apply(config)
        #expect(call.pausedID == nil)
    }

    @Test func aCallQuietForLessStaysOpen() {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 14)
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test(arguments: [nil, 0, -5]) func noQuietSpellMeansNever(minutes: Int?) {
        let room = room(hangingUpAfter: minutes)
        let call = call(in: room, quietFor: 10_000)
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func aNewQuietSpellAppliesToTheCallsAlreadyOpen() {
        let room = room(hangingUpAfter: nil)
        let call = call(in: room, quietFor: 16)
        var config = LairConfig(agents: [call.agent])
        config.hangUpAfterMinutes = 15
        room.apply(config)
        room.hangUpQuietCalls()
        #expect(!call.inCall)
    }

    @Test(arguments: [CallState.thinking, .speaking, .listening, .waiting])
    func aCallInTheMiddleOfSomethingStaysOpen(state: CallState) {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16)
        call.state = state
        room.hangUpQuietCalls()
        #expect(call.state == state)
    }

    @Test func anAgentWorkingInTheBackgroundStays() {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16, session: FakeSession(workingInBackground: true))
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func anAnswerYouHaventHeardKeepsTheCallOpen() {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16)
        call.unread = true
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func openingAnAnswerYouHadntHeardStartsTheQuietAgain() {
        let room = room(hangingUpAfter: 15)
        room.setSilent(true)
        let call = call(in: room, quietFor: 16)
        call.unread = true
        room.focus(call)
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func theQuietStartsAgainAfterEachTurn() {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16)
        call.state = .thinking
        call.state = .ready
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func guestsKeepTheirOwnIdleTime() {
        let room = room(hangingUpAfter: 15)
        let guest = room.call(for: Guest(id: "g", name: "guest"))
        guest.quietSince = .now - 16 * 60
        room.hangUpQuietCalls()
        #expect(guest.inCall)
    }

    @Test(.timeLimit(.minutes(1))) func theSweepHangsUpQuietCalls() async {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16)
        let sweep = Task { await room.sweep(every: .milliseconds(5)) }
        defer { sweep.cancel() }
        while call.inCall, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(!call.inCall)
    }
}
