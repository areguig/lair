import AgentKitACP
import Foundation
import LairMCP
import os

/// Runs the server behind `ask_agent` while Lair is open, and knows which call each token belongs to.
@MainActor final class ColleagueLink {
    /// Where the server answers, once it runs.
    var url: URL?
    private var callIDs: [String: String] = [:]
    private var server: Task<Void, Never>?
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "lair", category: "agent")

    private weak var room: Room?

    func start(for room: Room) {
        self.room = room
        room.colleagueLink = self
        let server = ColleagueServer(
            knows: { [weak self] token in await self?.callID(of: token) != nil },
            ask: { [weak self] token, name, question in await self?.ask(name, question, token: token) ?? "The call has ended." })
        // Runs as long as the app does.
        self.server = Task { [self] in
            do {
                try await server.run { [self] url in await runs(at: url) }
            } catch {
                Self.log.error("ask_agent server: \(error, privacy: .public)")
            }
        }
    }

    private func runs(at url: URL) { self.url = url }

    private func callID(of token: String) -> String? { callIDs[token] }

    private func ask(_ name: String, _ question: String, token: String) async -> String? {
        guard let id = callIDs[token], let room else { return nil }
        return await room.askAgent(name, question, from: id)
    }

    /// The server as one call reaches it, with a token of its own; nil until it runs.
    func access(for callID: String) -> AcpSession.MCPServer? {
        guard let url else { return nil }
        revoke(callID)
        let token = UUID().uuidString
        callIDs[token] = callID
        return .init(name: ColleagueServer.name, url: url, headers: ["Authorization": "Bearer \(token)"])
    }

    func hasAccess(_ callID: String) -> Bool { callIDs.values.contains(callID) }

    func revoke(_ callID: String) {
        callIDs = callIDs.filter { $0.value != callID }
    }
}
