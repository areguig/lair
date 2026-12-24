@testable import Lair
import LairCore
import Testing

@MainActor struct RoleTests {
    private func room(role: String?) -> Room {
        var agent = AgentConfig(id: "iris", name: "Iris", preset: .claude, voice: "anna", color: "#000000")
        agent.role = role
        return Room(config: LairConfig(agents: [agent]))
    }

    /// What it's for while nothing happens, what it's doing when something does.
    @Test func theRoleShowsUntilTheAgentIsBusy() {
        let call = room(role: "Security").calls[0]
        #expect(call.subtitle == "Security")
        call.state = .ready
        #expect(call.subtitle == "Security")
        for state in [CallState.listening, .thinking, .speaking, .waiting] {
            call.state = state
            #expect(call.subtitle == state.label)
        }
        call.state = .ready
        call.atKeyboard = "x"
        #expect(call.subtitle == "At keyboard")
    }

    @Test(arguments: [nil, ""]) func withoutARoleItSaysWhereTheCallIs(_ role: String?) {
        let call = room(role: role).calls[0]
        for state in CallState.allCases {
            call.state = state
            #expect(call.subtitle == state.label)
        }
    }

    /// In the list only: agents on a call learn it on their next one, as Settings says.
    @Test func aNewRoleShowsWithoutANewCall() {
        let room = room(role: nil)
        room.connect(room.calls[0], to: FakeSession())
        var agent = room.calls[0].agent
        agent.role = "Tests"
        room.apply(LairConfig(agents: [agent]))
        #expect(room.calls[0].agent.role == "Tests" && room.calls[0].inCall)
    }
}
