import LairCore
import Synchronization

/// An agent that says nothing, and remembers whether it was stopped.
final class FakeSession: AgentSession {
    private let isStopped = Mutex(false)
    var stopped: Bool { isStopped.withLock { $0 } }

    func ask(_ text: String) throws -> AgentTurn { AgentTurn { $0.finish() } }
    func interrupt() {}
    func stop() { isStopped.withLock { $0 = true } }
}
