import AgentKit
import LairCore
import Synchronization

/// An agent that says nothing, and remembers whether it was stopped.
final class FakeSession: WorksInBackground {
    private let isStopped = Mutex(false)
    var stopped: Bool { isStopped.withLock { $0 } }

    private let decisions = Mutex<[String]>([])
    /// Every approval answered, in order: "id: decision".
    var answers: [String] { decisions.withLock { $0 } }

    private let pickedModels = Mutex<[String]>([])
    /// Every model asked for, in order.
    var models: [String] { pickedModels.withLock { $0 } }

    let isWorkingInBackground: Bool

    let resumableID: String?

    init(workingInBackground: Bool = false, resumableID: String? = nil) {
        (isWorkingInBackground, self.resumableID) = (workingInBackground, resumableID)
    }

    func ask(_ text: String) throws -> AgentTurn { AgentTurn { $0.finish() } }
    func answer(_ request: ApprovalRequest, decision: ApprovalDecision) throws {
        decisions.withLock { $0.append("\(request.id): \(decision)") }
    }
    func setModel(_ model: String) throws { pickedModels.withLock { $0.append(model) } }
    func interrupt() {}
    func stop() { isStopped.withLock { $0 = true } }
}
