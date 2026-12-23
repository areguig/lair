import Foundation
@testable import Lair
import LairCore
import Testing

/// `FakeSession` has no id a CLI could pick up, so a hand-off that runs says so instead of opening a terminal.
@MainActor struct KeyboardTests {
    private let room = Room(config: LairConfig(agents: [
        AgentConfig(id: "one", name: "One", kind: .acp, voice: "anna", color: "#000000"),
    ]))
    private var call: Call { room.calls[0] }
    private var handedOff: Bool { call.lines.contains { $0.text == "One can't go on at the keyboard." } }

    init() { room.connect(call, to: FakeSession()) }

    /// Long enough for a hand-off that shouldn't happen to show.
    private func settle() async { for _ in 0..<100 { await Task.yield() } }

    private func wait(until done: () -> Bool) async {
        while !done(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
    }

    @Test(.timeLimit(.minutes(1))) func betweenTurnsItGoesRightAway() async {
        room.pressKeyboard(call)
        #expect(!call.keyboardNext)
        await wait { handedOff }
        #expect(handedOff)
    }

    @Test(.timeLimit(.minutes(1))) func whileLairListensForYourReplyItGoesRightAway() async {
        call.state = .listening
        room.answering = .init(callID: call.id, since: .now)
        room.pressKeyboard(call)
        await wait { handedOff }
        #expect(handedOff)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [CallState.thinking, .speaking, .listening, .waiting])
    func duringATurnItGoesOnceTheTurnEnds(state: CallState) async {
        call.state = state
        room.pressKeyboard(call)
        await settle()
        #expect(call.keyboardNext && !handedOff)
        call.state = .ready
        await wait { handedOff }
        #expect(handedOff && !call.keyboardNext)
    }

    @Test func pressingAgainCancelsIt() async {
        call.state = .thinking
        room.pressKeyboard(call)
        room.pressKeyboard(call)
        call.state = .ready
        await settle()
        #expect(!call.keyboardNext && !handedOff)
    }

    @Test func hangingUpCancelsIt() async {
        call.state = .thinking
        room.pressKeyboard(call)
        room.hangUp(call)
        #expect(!call.keyboardNext)
        room.connect(call, to: FakeSession())
        await settle()
        #expect(!handedOff)
    }

    @Test func anApprovalIsWaitedForEvenWhileLairListensForIt() async {
        call.pendingApproval = ApprovalRequest(id: "a", tool: "shell", summary: "run it")
        call.state = .listening
        room.answering = .init(callID: call.id, since: .now)
        room.pressKeyboard(call)
        await settle()
        #expect(call.keyboardNext && !handedOff)
    }

    @Test func cuttingInKeepsItForTheNextTurn() async {
        call.state = .thinking
        room.pressKeyboard(call)
        room.interrupt(call)
        call.state = .listening
        await settle()
        #expect(call.keyboardNext && !handedOff)
    }

    @Test(.timeLimit(.minutes(1))) func whatTheAgentHasToSayByItselfComesFirst() async {
        call.state = .thinking
        call.ownTurnsWaiting = [AgentTurn { $0.finish() }]
        room.pressKeyboard(call)
        call.state = .ready
        room.becameFree(call)
        #expect(call.state == .thinking && call.keyboardNext)
        await wait { handedOff }
        #expect(handedOff)
    }

    @Test func outsideACallThereIsNothingToHandOff() async {
        room.hangUp(call)
        room.pressKeyboard(call)
        await settle()
        #expect(!call.keyboardNext && !handedOff)
    }
}
