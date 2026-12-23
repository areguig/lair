import AgentKit
import Foundation
@testable import Lair
import LairCore
import Testing

@MainActor struct ApprovalTests {
    private let room: Room
    private let session = FakeSession()
    private var call: Call { room.calls[0] }

    init() {
        var config = LairConfig(agents: [AgentConfig(id: "one", name: "One", kind: .acp, voice: "anna", color: "#000000")])
        config.listenForAnswers = false
        room = Room(config: config)
        room.connect(call, to: session)
        call.turnID = UUID()
        call.state = .thinking
    }

    private func request(_ id: String, spoken: String = "run a command") -> ApprovalRequest {
        ApprovalRequest(id: id, tool: "bash", summary: "make \(id)", spoken: spoken, canAlwaysAllow: true)
    }

    private func wait(until done: () -> Bool) async {
        while !done(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
    }

    @Test func nothingIsAnsweredUntilYouDo() async throws {
        try await room.ask(call, to: request("a"))
        #expect(call.pendingApproval?.id == "a" && call.state == .waiting && session.answers.isEmpty)
        room.answer(call, decision: .allowOnce)
        #expect(session.answers == ["a: allowOnce"])
        try await room.ask(call, to: request("b"))
        #expect(call.pendingApproval?.id == "b" && session.answers.count == 1)
    }

    @Test func allowingAllAnswersTheRestOfTheTurn() async throws {
        try await room.ask(call, to: request("a"))
        room.allowAll(call)
        try await room.ask(call, to: request("b", spoken: "edit a file"))
        #expect(session.answers == ["a: allowOnce", "b: allowOnce"])
        #expect(call.pendingApproval == nil && call.state == .thinking)
        #expect(call.lines.last?.text == "Allowed: make b")
    }

    @Test func allowingAllEndsWithTheTurn() async throws {
        try await room.ask(call, to: request("a"))
        room.allowAll(call)
        call.turnID = nil
        call.turnID = UUID()
        try await room.ask(call, to: request("b"))
        #expect(call.pendingApproval?.id == "b" && session.answers == ["a: allowOnce"])
    }

    @Test func cuttingInEndsAllowingAll() async throws {
        try await room.ask(call, to: request("a"))
        room.allowAll(call)
        room.interrupt(call)
        #expect(!call.allowingAll)
    }

    @Test func allowingAllNeedsARequestToAnswer() {
        room.allowAll(call)
        #expect(!call.allowingAll)
    }

    /// The second used to replace the first, which then never got an answer.
    @Test(.timeLimit(.minutes(1))) func requestsAtTheSameTimeWaitTheirTurn() async throws {
        try await room.ask(call, to: request("a"))
        try await room.ask(call, to: request("b"))
        #expect(call.pendingApproval?.id == "a")
        room.answer(call, decision: .deny)
        await wait { call.pendingApproval != nil }
        #expect(call.pendingApproval?.id == "b")
        room.answer(call, decision: .allowOnce)
        #expect(session.answers == ["a: deny", "b: allowOnce"])
    }

    @Test(.timeLimit(.minutes(1))) func allowingAllAnswersTheOnesAlreadyWaiting() async throws {
        for id in ["a", "b", "c"] { try await room.ask(call, to: request(id)) }
        room.allowAll(call)
        await wait { session.answers.count == 3 }
        #expect(session.answers == ["a: allowOnce", "b: allowOnce", "c: allowOnce"])
        #expect(call.pendingApproval == nil)
    }

    @Test func hangingUpDropsTheOnesWaiting() async throws {
        for id in ["a", "b"] { try await room.ask(call, to: request(id)) }
        room.hangUp(call)
        for _ in 0..<100 { await Task.yield() }
        #expect(call.pendingApproval == nil && session.answers == ["a: deny"])
    }

    @Test func anAgentSetToAllowEverythingIsNeverAskedAbout() async throws {
        call.agent.approvals = .everything
        try await room.ask(call, to: request("a"))
        #expect(session.answers == ["a: allowOnce"] && call.pendingApproval == nil)
        #expect(call.lines.last?.text == "Allowed: make a")
    }

    @Test func theSameKindAgainIsAskedInTwoWords() {
        #expect(room.question(for: request("a"), in: call) == .needsOK(action: "run a command"))
        #expect(room.question(for: request("b"), in: call) == .anotherOK)
        // Something new is always named, so a yes is never blind.
        #expect(room.question(for: request("c", spoken: "Edit a file"), in: call) == .needsOK(action: "edit a file"))
        call.turnID = UUID()
        #expect(room.question(for: request("d", spoken: "Edit a file"), in: call) == .needsOK(action: "edit a file"))
    }

    /// You click while your spoken answer is still being written down: it was for the first request, not the next.
    @Test(.timeLimit(.minutes(1)), arguments: ["Yes.", "Yes to all.", "No.", "Hmm."])
    func aLateSpokenAnswerNeverReachesTheNextRequest(heard: String) async throws {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        room.transcriber = { _ in
            start.yield()
            for await _ in gate { break }
            return heard
        }
        for id in ["a", "b", "c"] { try await room.ask(call, to: request(id)) }
        let hearing = room.sendAnswer([], in: call)
        for await _ in started { break }
        room.answer(call, decision: .allowOnce)
        await wait { call.pendingApproval != nil }
        open.yield()
        await hearing?.value
        #expect(call.pendingApproval?.id == "b" && !call.allowingAll)
        #expect(session.answers == ["a: allowOnce"])
    }

    /// The same, when the click comes before Lair even starts on what you said.
    @Test(arguments: [true, false]) func anAnswerOvertakenBeforeItIsReadIsDropped(sameTurn: Bool) async throws {
        var transcribed = false
        room.transcriber = { _ in
            transcribed = true
            return "Yes to all."
        }
        try await room.ask(call, to: request("a"))
        let hearing = room.sendAnswer([], in: call)
        // Nothing awaited since, so the task hasn't begun.
        room.answer(call, decision: .deny)
        if !sameTurn { call.turnID = UUID() }
        // A new turn may even reuse the id.
        call.pendingApproval = request(sameTurn ? "b" : "a")
        await hearing?.value
        #expect(!transcribed && !call.allowingAll && call.pendingApproval != nil)
        #expect(session.answers == ["a: deny"])
    }

    @Test func aSpokenAnswerSettlesTheRequestItWasFor() async throws {
        room.transcriber = { _ in "Yes to all." }
        try await room.ask(call, to: request("a"))
        await room.sendAnswer([], in: call)?.value
        #expect(session.answers == ["a: allowOnce"] && call.allowingAll)
    }

    /// Clicking while Lair listens for the answer ends the listening, so what you were saying isn't sent for the next one.
    @Test func answeringWhileListeningStopsListening() async throws {
        try await room.ask(call, to: request("a"))
        call.state = .listening
        room.answering = .init(callID: call.id, since: .now)
        room.answer(call, decision: .allowOnce)
        #expect(call.state == .thinking && room.answering == nil)
    }
}
