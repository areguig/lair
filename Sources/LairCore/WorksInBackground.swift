/// A session that knows when its agent still works between turns, so a quiet call isn't taken for a finished one.
public protocol WorksInBackground: AgentSession {
    var isWorkingInBackground: Bool { get }
}
