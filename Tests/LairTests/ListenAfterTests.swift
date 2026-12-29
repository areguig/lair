import AgentKit
import LairCore
import Testing
@testable import Lair

/// Lair listens for your reply once the agent has spoken, also when the agent did something by itself meanwhile.
@MainActor struct ListenAfterTests {
    /// Answers every question with a sentence.
    private struct Agent: AgentSession {
        func ask(_ text: String) throws -> AgentTurn { Self.turn(saying: "It's done.") }
        func answer(_ request: ApprovalRequest, decision: ApprovalDecision) throws {}
        func interrupt() {}
        func stop() {}

        static func turn(saying text: String?) -> AgentTurn {
            AgentTurn {
                if let text { $0.yield(.text(text)) } else { $0.yield(.activity(.thinking("Nothing to tell."))) }
                $0.finish()
            }
        }
    }

    private struct Failure: Error {}

    private let room = Room(config: LairConfig(agents: [
        AgentConfig(id: "one", name: "One", kind: .acp, voice: "anna", color: "#000000"),
    ]))
    private var call: Call { room.calls[0] }

    /// How often Lair listened by the time the call has nothing left to play.
    private func listens(waiting turns: [AgentTurn], typed: Bool = false) async -> Int {
        var count = 0
        room.listener = { _ in count += 1 }
        room.connect(call, to: Agent())
        call.state = .thinking
        call.ownTurnsWaiting = turns
        await room.converse(in: call, prompt: "Hi", speech: 0, start: .now, typed: typed)
        while !call.ownTurnsWaiting.isEmpty || call.state != .ready { try? await Task.sleep(for: .milliseconds(1)) }
        await call.turn?.value
        return count
    }

    @Test(.timeLimit(.minutes(1)), arguments: 0...2) func silentTurnsOfItsOwnDontKeepItFromListening(silentTurns: Int) async {
        #expect(await listens(waiting: (0..<silentTurns).map { _ in Agent.turn(saying: nil) }) == 1)
    }

    @Test(.timeLimit(.minutes(1))) func itListensOnceAfterNewsOfItsOwn() async {
        #expect(await listens(waiting: [Agent.turn(saying: "The build passed."), Agent.turn(saying: nil)]) == 1)
    }

    /// What it said before failing may still be playing, and Lair would hear itself.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func aTurnThatFailsMidSentenceDoesntOpenTheMicrophone(last: Bool) async {
        let failing = AgentTurn {
            $0.yield(.text("The build passed. "))
            $0.finish(throwing: Failure())
        }
        #expect(await listens(waiting: last ? [failing] : [failing, Agent.turn(saying: nil)]) == 0)
        #expect(call.lines.contains { $0.role == .problem })
    }

    @Test(.timeLimit(.minutes(1))) func aSilentTurnAfterATypedMessageDoesntOpenTheMicrophone() async {
        #expect(await listens(waiting: [Agent.turn(saying: nil)], typed: true) == 0)
    }

    @Test(.timeLimit(.minutes(1))) func aSilentTurnOnAQuietCallDoesntOpenTheMicrophone() async {
        var count = 0
        room.listener = { _ in count += 1 }
        room.connect(call, to: Agent())
        room.hear(Agent.turn(saying: nil), from: call)
        #expect(call.state == .thinking)
        await call.turn?.value
        #expect(call.state == .ready && count == 0)
    }
}
