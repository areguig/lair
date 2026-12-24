import Foundation
import Hummingbird
import MCP

/// Gives the agents Lair calls one tool, `ask_agent`, to put a question to another of your agents. Separate from
/// `GuestServer`, which is for sessions you start yourself and only runs when you turn it on.
/// Every call has its own token, so Lair knows who is asking.
public struct ColleagueServer: Sendable {
    /// Lair's name among an agent's MCP servers: not "lair", which an agent may already have for `GuestServer`.
    public static let name = "laircall"
    static let tool = Tool(
        name: "ask_agent",
        description: """
            Say something to another of the user's agents, through Lair, and get its answer: a question, or whatever the user \
            wants it told. Use it only when the user asks you to ask, tell, check with or pass something to that agent, never \
            on your own. The other agent hasn't heard this conversation, so include what it needs to know. It can take a while.
            """,
        inputSchema: .object([
            "type": "object",
            "properties": .object([
                "name": .object(["type": "string", "description": "The agent's name, as the user says it."]),
                "question": .object(["type": "string", "description": "What to say to it, complete: the question, or the message itself, such as the joke when asked to tell it a joke."]),
            ]),
            "required": .array(["name", "question"]),
        ]))
    /// How Claude titles its request to use the tool. Agents that run tools through a shell or code aren't recognised:
    /// their title is free text that could hold anything else too.
    public static let approvalTitle = "mcp__\(name)__\(tool.name)"

    private let knows: @Sendable (String) async -> Bool
    private let ask: @Sendable (_ token: String, _ name: String, _ question: String) async -> String

    public init(knows: @escaping @Sendable (String) async -> Bool,
                ask: @escaping @Sendable (_ token: String, _ name: String, _ question: String) async -> String) {
        self.knows = knows
        self.ask = ask
    }

    /// Serves until cancelled, to this Mac only, on a free port told to `ready`.
    public func run(ready: @escaping @Sendable (URL) async -> Void) async throws {
        let router = Router()
        router.post("mcp") { request, _ in
            let body = try await request.body.collect(upTo: 1 << 20)
            let (status, data) = await handle(Data(buffer: body), authorization: request.headers[.authorization])
            return Response(status: .init(code: status), headers: [.contentType: "application/json"],
                            body: .init(byteBuffer: ByteBuffer(data: data)))
        }
        // Nothing to push, so no event stream; the protocol allows refusing it.
        router.get("mcp") { _, _ in Response(status: .methodNotAllowed) }
        router.delete("mcp") { _, _ in Response(status: .ok) }
        let app = Application(router: router, configuration: .init(address: .hostname("127.0.0.1", port: 0)),
                              onServerRunning: { channel in
            if let port = channel.localAddress?.port { await ready(URL(string: "http://127.0.0.1:\(port)/mcp")!) }
        })
        try await app.runService(gracefulShutdownSignals: [])
    }

    private struct Message: Decodable {
        let id: Value?
        let method: String
        let params: Value?
    }

    func handle(_ body: Data, authorization: String?) async -> (status: Int, body: Data) {
        guard let token = authorization.flatMap({ $0.hasPrefix("Bearer ") ? String($0.dropFirst(7)) : nil }), await knows(token)
        else { return (401, Data("{}".utf8)) }
        guard let message = try? JSONDecoder().decode(Message.self, from: body) else { return (400, Data("{}".utf8)) }
        // Notifications have no id and want no answer.
        guard let id = message.id else { return (202, Data()) }
        func answer(_ key: String, _ value: Value) -> (Int, Data) {
            (200, (try? JSONEncoder().encode(Value.object(["jsonrpc": "2.0", "id": id, key: value]))) ?? Data())
        }
        switch message.method {
        case "initialize":
            return answer("result", .object([
                "protocolVersion": message.params?.objectValue?["protocolVersion"] ?? "2025-06-18",
                "capabilities": .object(["tools": .object([:])]),
                "serverInfo": .object(["name": .string(Self.name), "version": "1"]),
            ]))
        case "ping":
            return answer("result", .object([:]))
        case "tools/list":
            return answer("result", .object(["tools": .array([.object([
                "name": .string(Self.tool.name), "description": .string(Self.tool.description ?? ""),
                "inputSchema": Self.tool.inputSchema,
            ])])]))
        case "tools/call":
            let arguments = message.params?.objectValue?["arguments"]?.objectValue
            func argument(_ name: String) -> String {
                (arguments?[name]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            func result(_ text: String, isError: Bool = false) -> (Int, Data) {
                answer("result", .object(["content": .array([.object(["type": "text", "text": .string(text)])]), "isError": .bool(isError)]))
            }
            guard message.params?.objectValue?["name"]?.stringValue == Self.tool.name else { return result("Unknown tool.", isError: true) }
            guard !argument("name").isEmpty, !argument("question").isEmpty
            else { return result("Say who to ask and what: name and question.", isError: true) }
            return result(await ask(token, argument("name"), argument("question")))
        default:
            return answer("error", .object(["code": -32601, "message": "Method not found"]))
        }
    }
}
