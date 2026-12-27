import Foundation
@testable import LairMCP
import MCP
import Testing

struct CallServerTests {
    private func server(_ tools: Set<AgentTool> = [.askAgent]) -> CallServer {
        CallServer(tools: { $0.hasPrefix("call-") ? tools : nil }, ask: { token, name, question in "\(token) asked \(name): \(question)" },
                   open: { "\($0) shows \($1.title)+\($1.content)+\($1.image)+\($1.choices.joined(separator: ","))?\($1.input)" },
                   close: { "\($0) closed it" })
    }

    private func send(_ method: String, _ params: String = "{}", to server: CallServer) async -> String {
        let body = Data(#"{"jsonrpc":"2.0","id":1,"method":"\#(method)","params":\#(params)}"#.utf8)
        return String(decoding: await server.handle(body, authorization: "Bearer call-1").body, as: UTF8.self)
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

    @Test(arguments: [([], []), ([.askAgent], ["ask_agent"]), ([.box], ["open_box", "close_box"])] as [(Set<AgentTool>, [String])])
    func aCallHasOnlyTheToolsItWasGiven(_ tools: Set<AgentTool>, _ names: [String]) async {
        let server = server(tools)
        let list = await send("tools/list", to: server)
        for name in ["ask_agent", "open_box", "close_box"] {
            #expect(list.contains(#""name":"\#(name)""#) == names.contains(name))
            let answer = await send("tools/call", #"{"name":"\#(name)","arguments":{"name":"Iris","question":"Why?","content":"C"}}"#, to: server)
            #expect(answer.contains("Unknown tool") != names.contains(name))
        }
    }

    @Test func theBoxGetsWhatTheAgentWrote() async {
        let server = server([.box])
        func open(_ arguments: String) async -> String { await send("tools/call", #"{"name":"open_box","arguments":\#(arguments)}"#, to: server) }
        #expect(await open(#"{"title":" T ","content":"C","image":"~/a.png","choices":["a","",3,"b"]}"#).contains("call-1 shows T+C+~"))
        #expect(await open(#"{"choices":["a","",3,"b"]}"#).contains("+a,b"))
        #expect(await open(#"{"input":" Project name "}"#).contains("?Project name"))
        #expect(await open(#"{"title":"T","input":" "}"#).contains(#""isError":true"#))
        let long = String(repeating: "x", count: CallServer.longestContent + 1)
        #expect(await open(#"{"content":"\#(long)"}"#).contains("Too long"))
        #expect(await send("tools/call", #"{"name":"close_box"}"#, to: server).contains("call-1 closed it"))
    }

    @Test func aQuestionNeedsSomeoneAndSomething() async {
        let call = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"ask_agent","arguments":{"name":"Iris","question":" "}}}"#.utf8)
        let body = String(decoding: await server().handle(call, authorization: "Bearer call-1").body, as: UTF8.self)
        #expect(body.contains("Say who to ask") && body.contains(#""isError":true"#))
        #expect(await server().handle(Data("nonsense".utf8), authorization: "Bearer call-1").status == 400)
    }
}
