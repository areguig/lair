@testable import Lair
import LairCore
import Testing

@MainActor struct ModelSwitchTests {
    /// A menu click gives the exact name, even next to one that sounds the same.
    @Test(arguments: ["Sonnet 5.6", "Sonnet 5-6"]) func theModelYouClickIsTheOneYouGet(_ clicked: String) async {
        let room = Room(config: LairConfig(agents: [AgentConfig(id: "one", name: "One", kind: .acp, voice: "anna", color: "#000000")]))
        let call = room.calls[0], session = FakeSession()
        room.connect(call, to: session)
        call.models = ["Sonnet 5.6", "Sonnet 5-6"]
        await room.run(.model(clicked), in: call)
        #expect(session.models == [clicked] && call.model == clicked)
    }
}
