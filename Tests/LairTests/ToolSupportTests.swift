import AgentKit
import AgentKitACP
import Foundation
import LairCore
import Synchronization
import Testing
@testable import Lair

/// Whether an agent can ask another itself depends on what it announces as its session opens, not on who it is.
@MainActor struct ToolSupportTests {
    /// An agent that opens a session and says whether it takes tool servers over HTTP.
    private final class Agent: LineChannel {
        let lines: AsyncThrowingStream<Data, Error>
        private let says: AsyncThrowingStream<Data, Error>.Continuation
        private let http: Bool
        /// Whether it keeps its first answer until told to give it.
        private let slow: Bool
        private let held = Mutex<Data?>(nil)

        init(http: Bool, slow: Bool = false) {
            self.http = http
            self.slow = slow
            (lines, says) = AsyncThrowingStream<Data, Error>.makeStream()
        }

        func send(_ line: Data) throws {
            guard let message = try JSONSerialization.jsonObject(with: line) as? [String: Any], let id = message["id"] else { return }
            let result = message["method"] as? String == "initialize"
                ? #"{"protocolVersion":1,"agentCapabilities":{"mcpCapabilities":{"http":\#(http)}}}"# : #"{"sessionId":"s1"}"#
            let answer = Data(#"{"jsonrpc":"2.0","id":\#(id),"result":\#(result)}"#.utf8)
            if slow, message["method"] as? String == "initialize" { held.withLock { $0 = answer } } else { says.yield(answer) }
        }

        var isHolding: Bool { held.withLock { $0 != nil } }
        func answer() { if let answer = held.withLock({ $0 }) { says.yield(answer) } }

        func close() { says.finish() }
    }

    private func session(http: Bool) -> AcpSession {
        AcpSession(channel: Agent(http: http), settings: .init(directory: "/tmp", preamble: nil, ownTurnQuiet: .seconds(1)))
    }

    /// Two agents, the first on a call that was given access to the tool.
    private func room() -> (Room, CallLink) {
        let room = Room(config: LairConfig(agents: ["Atlas", "Iris", "Sage"].map {
            AgentConfig(id: $0.lowercased(), name: $0, kind: .acp, voice: "anna", color: "#000000")
        }))
        let link = CallLink()
        link.url = URL(string: "http://127.0.0.1:1/mcp")
        room.callLink = link
        _ = link.access(for: "atlas", to: [.askAgent])
        return (room, link)
    }

    @Test(arguments: [true, false]) func anAgentAsksAnotherItselfOnlyIfItTakesTools(http: Bool) async {
        let (room, link) = room()
        let session = session(http: http)
        room.connect(room.calls[0], to: session)
        #expect(await session.canUseServers == http)
        // The room learns it at the same moment; give its task its turn.
        for _ in 0..<200 where link.hasAccess("atlas", to: .askAgent) != http { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(room.canAsk(room.calls[1], from: room.calls[0]) == http)
        session.stop()
    }

    /// Room hears "Ask Iris…" before the agent has said whether it takes tools.
    private func askEarly(http: Bool, meanwhile: (Room) -> Void = { _ in }) async -> Room {
        let (room, link) = room()
        // The room only holds it weakly.
        defer { withExtendedLifetime(link) {} }
        let agent = Agent(http: http, slow: true)
        room.connect(room.calls[0], to: AcpSession(channel: agent, settings: .init(directory: "/tmp", preamble: nil, ownTurnQuiet: .seconds(1))))
        room.connect(room.calls[1], to: FakeSession())
        room.transcriber = { _ in "Ask Iris how she is" }
        while !agent.isHolding { try? await Task.sleep(for: .milliseconds(1)) }
        let turn = Task { await room.reply(in: room.calls[0], to: []) }
        room.calls[0].turn = turn
        try? await Task.sleep(for: .milliseconds(50))
        #expect(room.calls.allSatisfy { $0.lines.isEmpty })
        meanwhile(room)
        agent.answer()
        for _ in 0..<400 where room.calls.allSatisfy({ $0.lines.isEmpty }) { try? await Task.sleep(for: .milliseconds(5)) }
        return room
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func aFirstQuestionWaitsToKnowWhoAsksIt(http: Bool) async {
        let room = await askEarly(http: http)
        func heard(_ call: Call) -> Bool { call.lines.contains { $0.role == .you && $0.text == "Ask Iris how she is" } }
        #expect(heard(room.calls[0]) == http && heard(room.calls[1]) != http)
        #expect(room.focusedID == (http ? "atlas" : "iris"))
        room.hangUp(room.calls[0])
    }

    @Test(.timeLimit(.minutes(1))) func hangingUpWhileItWaitsDropsTheQuestion() async {
        let room = await askEarly(http: false) { room in
            room.hangUp(room.calls[0])
            room.connect(room.calls[0], to: FakeSession())
        }
        #expect(room.calls.allSatisfy { $0.lines.isEmpty } && room.focusedID == "atlas")
    }

    /// You named who asks, and it was called anew while Lair waited for its first answer.
    @Test(.timeLimit(.minutes(1))) func aNamedAgentCalledAnewAnswersForItself() async {
        let (room, link) = room()
        defer { withExtendedLifetime(link) {} }
        func connectIris(_ agent: Agent) async {
            _ = link.access(for: "iris", to: [.askAgent])
            room.connect(room.calls[1], to: AcpSession(channel: agent, settings: .init(directory: "/tmp", preamble: nil, ownTurnQuiet: .seconds(1))))
            while !agent.isHolding { try? await Task.sleep(for: .milliseconds(1)) }
        }
        let words = "Iris, ask Sage how she is"
        room.transcriber = { _ in words }
        room.connect(room.calls[0], to: FakeSession())
        room.connect(room.calls[2], to: FakeSession())
        await connectIris(Agent(http: true, slow: true))
        let turn = Task { await room.reply(in: room.calls[0], to: []) }
        try? await Task.sleep(for: .milliseconds(20))
        room.hangUp(room.calls[1])
        let next = Agent(http: false, slow: true)
        await connectIris(next)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(room.calls.allSatisfy { $0.lines.isEmpty })
        next.answer()
        await turn.value
        #expect(room.focusedID == "sage")
        #expect(room.calls[2].lines.contains { $0.role == .you } && !room.calls[1].lines.contains { $0.role == .you })
        room.hangUp(room.calls[1])
    }

    @Test func anEarlierCallsAnswerLeavesTheNextOneAlone() async {
        let (room, link) = room()
        let earlier = session(http: false), next = session(http: true)
        room.connect(room.calls[0], to: earlier)
        room.connect(room.calls[0], to: next)
        #expect(await !earlier.canUseServers)
        #expect(await next.canUseServers)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(link.hasAccess("atlas", to: .askAgent))
        earlier.stop()
        next.stop()
    }
}
