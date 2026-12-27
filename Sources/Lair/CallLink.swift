import AgentKitACP
import Foundation
import LairCore
import LairMCP
import os

/// Runs the server with the agents' tools while Lair is open, and knows which call each token belongs to.
@MainActor final class CallLink {
    /// Where the server answers, once it runs.
    var url: URL?
    private struct Access { let callID: String, tools: Set<AgentTool> }
    /// By token.
    private var access: [String: Access] = [:]
    private var server: Task<Void, Never>?
    /// Off the main thread: a large photo takes a moment to read. Settable so tests can hold it.
    var readPicture: @Sendable (String) async -> Box.Picture? = { path in await Task.detached { Box.Picture(path: path) }.value }
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "lair", category: "agent")

    private weak var room: Room?

    func start(for room: Room) {
        self.room = room
        room.callLink = self
        let server = CallServer(
            tools: { [weak self] token in await self?.access[token]?.tools },
            ask: { [weak self] token, name, question in await self?.ask(name, question, token: token) ?? "The call has ended." },
            open: { [weak self] token, request in await self?.open(request, token: token) ?? "The call has ended." },
            close: { [weak self] token in await self?.close(token: token) ?? "The call has ended." })
        // Runs as long as the app does.
        self.server = Task { [self] in
            do {
                try await server.run { [self] url in await runs(at: url) }
            } catch {
                Self.log.error("call tools server: \(error, privacy: .public)")
            }
        }
    }

    private func runs(at url: URL) { self.url = url }

    private func ask(_ name: String, _ question: String, token: String) async -> String? {
        guard let id = access[token]?.callID, let room else { return nil }
        return await room.askAgent(name, question, from: id)
    }

    func open(_ request: CallServer.BoxRequest, token: String) async -> String? {
        guard access[token] != nil else { return nil }
        var picture: Box.Picture?
        if !request.image.isEmpty {
            picture = await readPicture(request.image)
            if picture == nil { return "There's no picture Lair can open at \(request.image). Give the full path of an image file." }
        }
        // Only now: you may have hung up while the picture was read, and the agent's next call has a token of its own.
        guard let id = access[token]?.callID, let room else { return nil }
        return room.open(Box(title: request.title, markdown: request.content, picture: picture, choices: request.choices,
                             input: request.input.isEmpty ? nil : request.input), from: id)
    }

    private func close(token: String) -> String? {
        guard let id = access[token]?.callID, let room else { return nil }
        return room.closeBox(from: id)
    }

    /// The server as one call reaches it, with a token of its own; nil until it runs, or with no tools to give.
    func access(for callID: String, to tools: Set<AgentTool>) -> AcpSession.MCPServer? {
        guard let url, !tools.isEmpty else { return nil }
        revoke(callID)
        let token = UUID().uuidString
        access[token] = Access(callID: callID, tools: tools)
        return .init(name: CallServer.name, url: url, headers: ["Authorization": "Bearer \(token)"])
    }

    func hasAccess(_ callID: String, to tool: AgentTool) -> Bool {
        access.values.contains { $0.callID == callID && $0.tools.contains(tool) }
    }

    func revoke(_ callID: String) {
        access = access.filter { $0.value.callID != callID }
    }
}
