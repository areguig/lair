import Foundation
import Security

/// Registers Lair in the config of each coding agent that can join it, under one server name.
public enum GuestConnection {
    /// The same name everywhere, so omp, which also reads Claude Code's servers, keeps only one.
    public static let serverName = "lair"

    /// The bearer token agents send, made once and kept in the Keychain.
    public static func token() throws -> String {
        let service = GuestSettings.keychainService, account = GuestSettings.keychainAccount
        if let token = Keychain.password(service: service, account: account) { return token }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw Failure.noRandom }
        let token = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        try Keychain.setPassword(token, service: service, account: account)
        return token
    }

    public enum Failure: LocalizedError {
        case noRandom
        case command(String)

        public var errorDescription: String? {
            switch self {
            case .noRandom: "Couldn't make a token."
            case .command(let output): output
            }
        }
    }

    /// omp: its user `mcp.json`, through AgentKit, under Lair's name.
    public struct Omp: Sendable {
        let registration: MCPRegistration.Omp
        public var file: URL { registration.file }

        public static let standard = Omp(file: MCPRegistration.Omp.standardFile)

        public init(file: URL) {
            registration = .init(name: serverName, file: file)
        }

        public var isConnected: Bool { registration.isConnected }

        /// omp gives up on a tool call after 30 s unless told otherwise, so its timeout covers the answer wait.
        public func connect(url: URL, token: String, answerSeconds: Int) throws {
            try registration.connect(url: url, token: token, timeoutSeconds: answerSeconds + 30)
        }

        public func disconnect() throws {
            try registration.disconnect()
        }
    }

    /// Claude Code: through its own CLI, at user scope, so every session on this Mac can join.
    public struct ClaudeCode: Sendable {
        let registration: MCPRegistration.ClaudeCode
        public var command: String { registration.command }

        public init(command: String = "claude", environment: [String: String]) {
            registration = .init(name: serverName, command: command, environment: environment)
        }

        public func isConnected() async -> Bool { await registration.isConnected() }

        public func connect(url: URL, token: String) async throws {
            try await Self.saying { try await registration.connect(url: url, token: token) }
        }

        public func disconnect() async throws {
            try await Self.saying { try await registration.disconnect() }
        }

        private static func saying(_ work: () async throws -> Void) async throws {
            do { try await work() } catch let failure as MCPRegistration.Failure { throw Failure.command(failure.output) }
        }
    }

    /// Whether `command` runs at all on the login shell's PATH.
    public static func isInstalled(_ command: String, environment: [String: String]) async -> Bool {
        await MCPRegistration.isInstalled(command, environment: environment)
    }
}
