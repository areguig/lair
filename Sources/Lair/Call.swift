import Foundation
import AgentKitACP
import LairCore
import LairMCP
import LairVoice
import Observation
import os

/// One agent you can call; while in a call it holds a live session.
@Observable @MainActor final class Call: @MainActor Identifiable {
    typealias State = CallState

    struct Line: Identifiable {
        /// `info` is what Lair tells you along the way; `problem` is something that went wrong.
        /// `box` is what the agent showed under the notch.
        enum Role { case you, agent, info, problem, box }
        /// A button next to a line, so a problem comes with its way out.
        enum Action: Equatable { case openSettings, showLog(agentID: String) }
        let id = UUID()
        let role: Role
        var text: String
        var action: Action?
        /// Links, paths and commands the agent showed instead of saying (`<show>…</show>`), where they sit in the text.
        var shown: [Shown] = []
        var box: Box?
    }

    var agent: AgentConfig
    var state = State.offline {
        didSet {
            guard state == .ready, oldValue != .ready else { return }
            quietSince = .now
            becameReady?()
        }
    }
    /// When the call last became free: every turn, question and approval ends there.
    @ObservationIgnored var quietSince = Date.distantPast
    /// Set by the room, so a turn the agent took by itself is heard as soon as the call is free, however it got free.
    @ObservationIgnored var becameReady: (@MainActor () -> Void)?
    var lines: [Line] = []
    /// The session you went on with in the agent's CLI: Lair stays quiet for it until it comes back.
    var atKeyboard: String?
    /// You asked for the keyboard during a turn: it goes there once the call is free.
    var keyboardNext = false
    var pendingApproval: ApprovalRequest?
    /// Requests that came while another was waiting for you, oldest first.
    @ObservationIgnored var approvalsWaiting: [ApprovalRequest] = []
    /// You said yes to everything until this turn ends.
    @ObservationIgnored var allowingAll = false
    /// The last action asked about out loud this turn, and whether "needs your OK" was said from the background.
    @ObservationIgnored var lastAsked: String?
    @ObservationIgnored var saidNeedsOK = false
    /// Finished or needs you while you were talking to someone else.
    var unread = false {
        // Now you can hear it: the quiet starts here, not when the agent finished.
        didSet { if oldValue, !unread { quietSince = .now } }
    }
    /// Another agent's turn that this call is answering a question for: it isn't heard, the asker tells you.
    struct AskedBy: Equatable { let callID: String, turnID: UUID }
    @ObservationIgnored var askedBy: AskedBy?
    /// The call this one was opened to answer: it only holds the microphone while you talk, and ends with that call. Nil
    /// once you've said something to it yourself.
    @ObservationIgnored var openedFor: String?
    /// What you're saying in this call, from pressing talk until Lair knows who it's for.
    struct Utterance {
        let id = UUID()
        /// You hung up on the call this one was opened for meanwhile: this one ends too, unless the words are for it.
        var askerHungUp = false
    }
    @ObservationIgnored var utterance: Utterance?
    /// Who you were talking to when this call needed your OK for another agent's question.
    @ObservationIgnored var focusBackTo: String?
    /// Model and thinking level, once the agent says.
    var details: String?
    /// The model you switched to during the conversation; nil for the one in Settings.
    @ObservationIgnored var model: String?
    /// A conversation the agent can go on with later. Another program or folder doesn't have it.
    struct Conversation: Equatable {
        let id: String, command: [String]?, directory: String?

        init(id: String, with agent: AgentConfig) {
            (self.id, command, directory) = (id, agent.launchCommand, agent.directory)
        }

        func belongs(to agent: AgentConfig) -> Bool { self == Conversation(id: id, with: agent) }
    }

    /// This call's conversation, once it's open.
    @ObservationIgnored var conversation: Conversation?
    /// The conversation a quiet spell hung up on: the next call goes on with it. Hanging up yourself ends it.
    @ObservationIgnored var paused: Conversation?
    /// Models the agent offers on this call, once it lists them.
    var models: [String] = []
    /// The thinking level this call runs at, as last set.
    var thinking: String?
    /// A thinking level asked for mid-call that the agent can only take from its next call.
    @ObservationIgnored var thinkingNextCall: String?
    /// What the agent said while another agent had the floor, heard when you switch to it.
    @ObservationIgnored var unheard: [String] = []
    /// Says what's in `unheard`; one at a time, so there's only one to stop.
    @ObservationIgnored var replay: Task<Void, Never>?
    @ObservationIgnored var session: (any AgentSession)?
    /// Done once the agent has said whether it takes the tools it was offered.
    @ObservationIgnored var toolsKnown: Task<Void, Never>?
    @ObservationIgnored var turn: Task<Void, Never>?
    /// Identifies the running turn, so an interrupted one can't reset the state of the next.
    @ObservationIgnored var turnID: UUID? {
        // Everything about approvals lasts one turn, however it ends.
        didSet {
            guard turnID != oldValue else { return }
            approvalsWaiting = []
            allowingAll = false
            lastAsked = nil
            saidNeedsOK = false
        }
    }
    /// Turns the agent took by itself while the call was busy, oldest first; heard as soon as it's ready.
    @ObservationIgnored var ownTurnsWaiting: [AgentTurn] = []
    /// What other agents answered for this one while you talked to them; sent before its next turn.
    @ObservationIgnored var context: [String] = []
    /// The session you started yourself on this Mac that this call is, while it's connected.
    var visitor: Guest?
    /// Driven by a session on this Mac: it speaks and asks on its own, you only answer.
    var guest: Bool { visitor != nil || stranger }
    /// A session that matches none of your agents: it's in the room only while it's connected.
    var stranger: Bool { agent.kind == .guest }
    /// A visitor's working folder, as it told Lair.
    var folder: URL?
    /// When a guest last said anything; quiet ones leave.
    @ObservationIgnored var heard = Date.distantPast
    /// A guest's question waiting for your answer, with what it asked and until when it waits.
    @ObservationIgnored var question: CheckedContinuation<String?, Never>?
    var questionText: String?
    /// The options it offered, shown as buttons; empty for an open question.
    var questionChoices: [String] = []
    var questionSince: Date?
    var questionDeadline: Date?

    /// What the agent shows under the notch, until you or it closes it.
    var box: Box?

    /// Paused on something only you can give: an OK, or a guest's answer.
    var awaitsYou: Bool { pendingApproval != nil || questionText != nil }
    var idle: State { awaitsYou ? .waiting : .ready }
    /// Where it is once its voice is cut off: a running turn goes on.
    var silenced: State { turnID == nil || awaitsYou ? idle : .thinking }

    init(agent: AgentConfig) {
        self.agent = agent
    }

    var id: String { agent.id }
    var inCall: Bool { state != .offline }

    /// You're talking: what it hadn't said yet waits until Lair knows you said something.
    func pauseReplay() {
        replay?.cancel()
        replay = nil
    }

    /// You answered, or it moved on: what it hadn't said yet stays in the transcript.
    func dropUnheard() {
        pauseReplay()
        unheard = []
    }

    /// Readies the next session: going on with a conversation keeps the model and thinking level it had.
    func prepareSession(reopening: Bool) {
        if !reopening { (model, thinking) = (nil, nil) }
        thinking = thinkingNextCall ?? thinking ?? agent.thinking
    }

    /// Your own agent with nothing going on since `cutoff`, and nothing it said that you haven't heard.
    func isQuiet(since cutoff: Date) -> Bool {
        !guest && state == .ready && !unread && quietSince < cutoff
            && (session as? any WorksInBackground)?.isWorkingInBackground != true
    }
}
