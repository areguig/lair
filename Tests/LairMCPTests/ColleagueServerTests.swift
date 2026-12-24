import Foundation
@testable import LairMCP
import MCP
import Testing

struct ColleagueServerTests {
    private func server() -> ColleagueServer {
        ColleagueServer(knows: { $0.hasPrefix("call-") }, ask: { token, name, question in "\(token) asked \(name): \(question)" })
    }

    @Test(.timeLimit(.minutes(1))) func anAgentAsksThroughARealClient() async throws {
        let (urls, found) = AsyncStream.makeStream(of: URL.self)
        let server = server()
        let running = Task { try await server.run { found.yield($0) } }
        defer { running.cancel() }
        var url: URL?
        for await ready in urls { url = ready; break }
        for token in ["call-1", "call-2"] {
            let client = Client(name: "test", version: "1")
            _ = try await client.connect(transport: HTTPClientTransport(endpoint: #require(url), streaming: false, requestModifier: {
                var request = $0
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                return request
            }))
            #expect(try await client.listTools().tools.map(\.name) == ["ask_agent"])
            let (content, isError) = try await client.callTool(name: "ask_agent", arguments: ["name": "Iris", "question": "Why?"])
            guard case .text(let text, _, _) = content.first else { Issue.record("no text"); return }
            #expect(text == "\(token) asked Iris: Why?" && isError != true)
            await client.disconnect()
        }
    }

    @Test func nobodyElseGetsIn() async {
        let list = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8)
        #expect(await server().handle(list, authorization: nil).status == 401)
        #expect(await server().handle(list, authorization: "Bearer other").status == 401)
        #expect(await server().handle(list, authorization: "Bearer call-1").status == 200)
    }

    @Test func aQuestionNeedsSomeoneAndSomething() async {
        let call = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"ask_agent","arguments":{"name":"Iris","question":" "}}}"#.utf8)
        let body = String(decoding: await server().handle(call, authorization: "Bearer call-1").body, as: UTF8.self)
        #expect(body.contains("Say who to ask") && body.contains(#""isError":true"#))
        #expect(await server().handle(Data("nonsense".utf8), authorization: "Bearer call-1").status == 400)
    }
}
