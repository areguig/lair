import Foundation
import Hummingbird
import MCP

/// What an agent can be given for its call.
public enum AgentTool: Sendable {
    /// `ask_agent`: puts a question to another of your agents.
    case askAgent
    /// `open_box` and `close_box`: shows something under the notch.
    case box
}

/// Gives the agents Lair calls their tools. Separate from `GuestServer`, which is for sessions you start yourself and
/// only runs when you turn it on. Every call has its own token, so Lair knows who is calling and which tools it has.
public struct CallServer: Sendable {
    /// Lair's name among an agent's MCP servers: not "lair", which an agent may already have for `GuestServer`.
    public static let name = "laircall"
    static let askAgent = Tool(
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
    // Not "show": agents also have the <show> tag, and take one for the other.
    static let openBox = Tool(
        name: "open_box",
        description: """
            Open a box at the top of the user's screen, to show what is better seen than heard. It replaces what the box showed. \
            Give `content`, `image` or both, `choices` when the user should pick one, and `input` when they should type something.
            """,
        inputSchema: .object([
            "type": "object",
            "properties": .object([
                "title": .object(["type": "string", "description": "A few words."]),
                "content": .object(["type": "string", "description": "Markdown: headings, lists, tables, links and fenced code. Use ```diff for changes. Keep it short: the box is about 60 characters wide."]),
                "image": .object(["type": "string", "description": "Full path of a picture on this Mac. It's shown first, above the content."]),
                "choices": .object(["type": "array", "items": .object(["type": "string"]), "description": "Up to six short options, shown as buttons. Don't repeat them in content."]),
                "input": .object(["type": "string", "description": "Adds a text field; this is the hint in it, such as \"Project name\". For exact text that speech recognition gets wrong: a name, a spelling, a foreign word. Never for a password: what's typed stays in the conversation."]),
            ]),
        ]))
    static let closeBox = Tool(name: "close_box", description: "Close the box you opened with open_box.",
                               inputSchema: .object(["type": "object", "properties": .object([:])]))

    /// What `open_box` was given, as the agent wrote it.
    public struct BoxRequest: Equatable, Sendable {
        public let title: String, content: String, image: String, choices: [String], input: String

        public init(title: String, content: String, image: String, choices: [String], input: String = "") {
            (self.title, self.content, self.image, self.choices, self.input) = (title, content, image, choices, input)
        }
    }

    /// How some agents title a request to use one of these tools. Those that run tools through a shell or code aren't
    /// recognised: their title is free text that could hold anything else too.
    public static let approvalTitles = Set([askAgent, openBox, closeBox].map { "mcp__\(name)__\($0.name)" })

    private let tools: @Sendable (_ token: String) async -> Set<AgentTool>?
    private let ask: @Sendable (_ token: String, _ name: String, _ question: String) async -> String
    private let open: @Sendable (_ token: String, BoxRequest) async -> String
    private let close: @Sendable (_ token: String) async -> String

    /// `tools` says what a token's call was given; nil when Lair doesn't know the token.
    public init(tools: @escaping @Sendable (_ token: String) async -> Set<AgentTool>?,
                ask: @escaping @Sendable (_ token: String, _ name: String, _ question: String) async -> String,
                open: @escaping @Sendable (_ token: String, BoxRequest) async -> String,
                close: @escaping @Sendable (_ token: String) async -> String) {
        self.tools = tools
        self.ask = ask
        self.open = open
        self.close = close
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
        guard let token = authorization.flatMap({ $0.hasPrefix("Bearer ") ? String($0.dropFirst(7)) : nil }), let given = await tools(token)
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
            let offered = (given.contains(.askAgent) ? [Self.askAgent] : []) + (given.contains(.box) ? [Self.openBox, Self.closeBox] : [])
            return answer("result", .object(["tools": .array(offered.map { .object([
                "name": .string($0.name), "description": .string($0.description ?? ""), "inputSchema": $0.inputSchema,
            ]) })]))
        case "tools/call":
            let (text, isError) = await use(message.params?.objectValue?["name"]?.stringValue, given: given,
                                            message.params?.objectValue?["arguments"]?.objectValue ?? [:], token: token)
            return answer("result", .object(["content": .array([.object(["type": "text", "text": .string(text)])]), "isError": .bool(isError)]))
        default:
            return answer("error", .object(["code": -32601, "message": "Method not found"]))
        }
    }

    private func use(_ tool: String?, given: Set<AgentTool>, _ arguments: [String: Value], token: String) async -> (text: String, isError: Bool) {
        func argument(_ name: String) -> String {
            (arguments[name]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch tool {
        case Self.askAgent.name where given.contains(.askAgent):
            guard !argument("name").isEmpty, !argument("question").isEmpty
            else { return ("Say who to ask and what: name and question.", true) }
            return (await ask(token, argument("name"), argument("question")), false)
        case Self.openBox.name where given.contains(.box):
            let request = BoxRequest(title: argument("title"), content: argument("content"), image: argument("image"),
                                     choices: (arguments["choices"]?.arrayValue ?? []).compactMap(\.stringValue).filter { !$0.isEmpty },
                                     input: argument("input"))
            guard !request.content.isEmpty || !request.image.isEmpty || !request.choices.isEmpty || !request.input.isEmpty
            else { return ("Give content, an image, choices or an input.", true) }
            // The box draws everything it holds, so a whole file would hold up the app.
            guard request.content.count <= Self.longestContent
            else { return ("Too long for the box. Show only the part that matters.", true) }
            return (await open(token, request), false)
        case Self.closeBox.name where given.contains(.box):
            return (await close(token), false)
        default:
            return ("Unknown tool.", true)
        }
    }

    static let longestContent = 20_000
}
