import Foundation
@testable import Lair
import LairCore
import LairMCP
import Testing

@MainActor struct HangUpTests {
    private let room = Room(config: LairConfig(agents: ["one", "two"].map {
        AgentConfig(id: $0, name: $0, kind: .acp, voice: "anna", color: "#000000")
    }))

    @Test func theShortcutHangsUpOnlyTheCallInFocus() throws {
        let sessions = room.calls.map { _ in FakeSession() }
        for (call, session) in zip(room.calls, sessions) {
            call.session = session
            call.state = .thinking
        }
        room.pressHangUp()
        #expect(room.calls.map(\.state) == [.offline, .thinking])
        #expect(sessions.map(\.stopped) == [true, false])
    }

    @Test func pressingAgainHangsUpTheOtherCallsButNotVisitors() {
        room.calls[1].state = .ready
        let visitor = room.call(for: Guest(id: "g", name: "visitor", client: "some-tool", folder: nil))
        room.pressHangUp()
        #expect(!room.calls[1].inCall)
        #expect(visitor.inCall)
    }

    @Test func theShortcutNeverStartsACall() {
        room.readiness = .ready
        room.pressHangUp()
        #expect(room.calls.allSatisfy { !$0.inCall && $0.lines.isEmpty })
    }

    @Test func theShortcutSendsAwayAVisitor() {
        let call = room.call(for: Guest(id: "g", name: "visitor", client: "some-tool", folder: nil))
        room.focus(call)
        room.pressHangUp()
        #expect(!room.calls.contains { $0 === call })
        #expect(room.focusedID == "one")
    }
}
