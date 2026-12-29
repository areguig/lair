/// A live conversation, where the microphone stays open: whether you're heard, what the talk shortcut does, and when a
/// quiet spell pauses it. What the agent is doing stays in `CallState`.
public struct LiveCall: Equatable, Sendable {
    public enum Microphone: Equatable, Sendable { case off, on, muted }

    /// What you see at a glance.
    public enum Status: Equatable, Sendable { case noCall, listening, agentBusy, muted, paused }

    /// What a press of the talk shortcut asks for. There's no "nothing": it always does something.
    public enum Press: Equatable, Sendable { case start, resume, unmute, cutIn, showListening }

    /// How long nobody talks before Lair stops listening.
    public static let patience: Duration = .seconds(5 * 60)

    private enum Phase { case noCall, open, muted, paused }
    private var phase = Phase.noCall
    private var quietSince = ContinuousClock.now

    public init() {}

    public var microphone: Microphone {
        switch phase {
        case .noCall, .paused: .off
        case .open: .on
        case .muted: .muted
        }
    }

    /// An agent that's offline has no call, even before `update` has seen it.
    public func status(agent: CallState) -> Status {
        guard agent != .offline else { return .noCall }
        return switch phase {
        case .noCall: .noCall
        case .open: agent == .thinking || agent == .speaking ? .agentBusy : .listening
        case .muted: .muted
        case .paused: .paused
        }
    }

    /// Whatever you press it for, you're heard afterwards. The caller does what it returns; for `start`, the microphone
    /// stays off until the caller says the call has `started`.
    public mutating func pressTalk(agent: CallState, at now: ContinuousClock.Instant = .now) -> Press {
        let press: Press = switch status(agent: agent) {
        case .noCall: .start
        case .paused: .resume
        case .muted: .unmute
        case .agentBusy: .cutIn
        case .listening: .showListening
        }
        (phase, quietSince) = (press == .start ? .noCall : .open, now)
        return press
    }

    /// The call `pressTalk` asked for is up. Not to be called when it couldn't start.
    public mutating func started(at now: ContinuousClock.Instant = .now) {
        (phase, quietSince) = (.open, now)
    }

    /// Does nothing while the microphone is off: there's nothing to mute.
    public mutating func toggleMute(at now: ContinuousClock.Instant = .now) {
        switch phase {
        case .noCall, .paused: return
        case .open: phase = .muted
        case .muted: phase = .open
        }
        quietSince = now
    }

    /// To call regularly during the call. `hearing` is whether you're talking; it changes nothing while the agent is busy.
    /// It pauses once nobody has talked for `patience`, but never while the agent works or waits for your answer. An
    /// agent that went offline ends the call.
    public mutating func update(agent: CallState, hearing: Bool, at now: ContinuousClock.Instant = .now) {
        guard agent != .offline else { return hangUp() }
        guard phase == .open || phase == .muted else { return }
        let agentIsFree = agent == .ready || agent == .listening
        if hearing || !agentIsFree {
            quietSince = now
        } else if now - quietSince >= Self.patience {
            phase = .paused
        }
    }

    public mutating func hangUp() { phase = .noCall }
}
