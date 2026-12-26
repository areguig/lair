import AgentKit
import AgentKitACP
import Foundation
import LairCore
import Testing
@testable import Lair

/// Whether an agent can ask another itself depends on what it announces as its session opens, not on who it is.
@MainActor struct ToolSupportTests {
    /// An agent that opens a session and says whether it takes tool servers over HTTP.
    private final class Agent: LineChannel {
        let lines: AsyncThrowingStream<Data, Error>
        private let says: AsyncThrowingStream<Data, Error>.Continuation
        private let http: Bool

        init(http: Bool) {
            self.http = http
            (lines, says) = AsyncThrowingStream<Data, Error>.makeStream()
        }

        func send(_ line: Data) throws {
            guard let message = try JSONSerialization.jsonObject(with: line) as? [String: Any], let id = message["id"] else { return }
            let result = message["method"] as? String == "initialize"
                ? #"{"protocolVersion":1,"agentCapabilities":{"mcpCapabilities":{"http":\#(http)}}}"# : #"{"sessionId":"s1"}"#
            says.yield(Data(#"{"jsonrpc":"2.0","id":\#(id),"result":\#(result)}"#.utf8))
        }

        func close() { says.finish() }
    }

    private func session(http: Bool) -> AcpSession {
        AcpSession(channel: Agent(http: http), settings: .init(directory: "/tmp", preamble: nil, ownTurnQuiet: .seconds(1)))
    }

    /// Two agents, the first on a call that was given access to the tool.
    private func room() -> (Room, CallLink) {
        let room = Room(config: LairConfig(agents: ["Atlas", "Iris"].map {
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
