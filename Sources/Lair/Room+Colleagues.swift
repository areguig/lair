import AgentKit
import Foundation
import LairCore
import os

extension Room {
    /// Agents that `call` may put a question to.
    func colleagues(of call: Call) -> [Call] {
        guard agentsAskEachOther else { return [] }
        return calls.filter { !$0.guest && $0 !== call && $0.agent.askable != false && !$0.agent.name.isEmpty }
    }

    /// Whether `call` can put a question to `target` itself, or could once called.
    func canAsk(_ target: Call, from call: Call) -> Bool {
        guard let callLink, call.agent.kind == .acp, colleagues(of: call).contains(where: { $0 === target }) else { return false }
        return call.inCall ? callLink.hasAccess(call.id, to: .askAgent) : callLink.url != nil
    }

    /// One agent's question to another, asked because you said so. What comes back is for the asking agent to read:
    /// the answer, or why there is none. After `patience` the answer is delivered as a turn of its own instead,
    /// before the asking agent gives up on the tool.
    func askAgent(_ name: String, _ question: String, from sourceID: String, patience: Duration = .seconds(45)) async -> String {
        guard agentsAskEachOther else { return "The user turned off agents asking each other, in Lair's settings." }
        guard let source = calls.first(where: { $0.id == sourceID }), source.inCall, let turnID = source.turnID
        else { return "You can only ask while you're answering the user." }
        guard source.askedBy == nil else {
            return "You're answering another agent, so you can't ask a third one. Answer with what you know."
        }
        let others = colleagues(of: source)
        guard let found = Addressing.name(name, among: others.map(\.agent.name)),
              let target = others.first(where: { $0.agent.name == found })
        else { return "You can't ask \(name). You can ask: \(others.map(\.agent.name).joined(separator: ", "))." }
        guard target.atKeyboard == nil else { return "\(found) is at the user's keyboard and can't answer now. Tell the user." }
        if !target.inCall { summon(target, for: source) }
        guard target.inCall else { return "\(found) couldn't be started. Tell the user." }
        guard target.state == .ready else { return "\(found) is busy with something else. Tell the user." }

        let asked = Call.AskedBy(callID: source.id, turnID: turnID)
        target.askedBy = asked
        // Only matters for a call another agent opened before: it now ends with the one that asked last.
        if target.openedFor != nil { target.openedFor = source.id }
        target.state = .thinking
        Self.log.notice("\(source.id, privacy: .public): asked \(target.id, privacy: .public)")
        source.lines.append(.init(role: .info, text: phrase(.asked(agent: found, question: question), in: source)))
        let before = target.lines.count
        let outcome = Outcome()
        target.turn = Task {
            await converse(in: target, prompt: VoicePrompt.asked(question, by: source.agent.name,
                                                                       // A Hermes agent may be on another machine.
                                                                       folder: target.agent.kind == .acp ? source.agent.directory : nil,
                                                                       language: target.agent.spokenLanguage),
                           speech: 0, start: Self.clock.now,
                           shown: .init(role: .info, text: phrase(.askedBy(agent: source.agent.name, question: question), in: target)),
                           typed: true)
            if target.askedBy == asked {
                target.askedBy = nil
                let answer = target.lines.dropFirst(before).filter { $0.role == .agent && !$0.text.isEmpty }.map(\.text)
                outcome.answer = answer.isEmpty ? nil : answer.joined(separator: " ")
            } else {
                outcome.stopped = true
            }
            outcome.finished = true
            // The asker is about to tell you: a quiet spell doesn't end its call just before.
            if !outcome.stopped { source.quietSince = .now }
            giveBackFocus(from: target)
        }
        // In the asking agent's voice, so the wait isn't a silence.
        if source.id == focusedID { _ = try? await say(phrase(.askingAgent(found), in: source), in: source) }

        let start = Self.clock.now
        while !outcome.finished {
            if Task.isCancelled || source.turnID != turnID {
                stopColleagues(of: source, askedIn: turnID)
                return "The user moved on."
            }
            if Self.clock.now - start >= patience {
                Task { await deliverLate(outcome, question: question, from: found, to: source) }
                return """
                    \(found) is still working on it. Tell the user in a few words that you're waiting for \(found): \
                    Lair gives you the answer when it comes. Don't ask again.
                    """
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard source.turnID == turnID else { return "The user moved on." }
        if let answer = outcome.answer {
            source.lines.append(.init(role: .info, text: phrase(.answered(agent: found, answer: answer), in: source)))
            return "\(found) answered: \(answer)"
        }
        return outcome.stopped ? "The user stopped \(found) before it answered." : "\(found) didn't answer. Tell the user."
    }

    @MainActor private final class Outcome {
        var finished = false, stopped = false
        var answer: String?
    }

    /// The answer came after the asking agent stopped waiting: it tells you as soon as it's free.
    private func deliverLate(_ outcome: Outcome, question: String, from name: String, to source: Call) async {
        let session = source.session as AnyObject?
        // The same call, not one started since.
        func stillOn() -> Bool { source.inCall && (source.session as AnyObject?) === session }
        while !outcome.finished, stillOn() { try? await Task.sleep(for: .milliseconds(100)) }
        guard !outcome.stopped else { return }
        while stillOn(), source.state != .ready || source.pendingApproval != nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard stillOn() else { return }
        let answer = outcome.answer ?? "(no answer)"
        source.state = .thinking
        source.turn = Task {
            await converse(in: source, prompt: VoicePrompt.lateAnswer(answer, to: question, from: name), speech: 0, start: Self.clock.now,
                           shown: .init(role: .info, text: phrase(.answered(agent: name, answer: answer), in: source)))
        }
    }

    /// You cut off the agent that asked: nobody is waiting for what it asked in that turn any more.
    func stopColleagues(of source: Call, askedIn turnID: UUID?) {
        guard let turnID else { return }
        stopColleagues { $0 == .init(callID: source.id, turnID: turnID) }
    }

    /// You hung up on the agent that asked: that ends all it asked in the call, also what outlasted the turn.
    func stopAllColleagues(of source: Call) {
        stopColleagues { $0.callID == source.id }
    }

    private func stopColleagues(where asked: (Call.AskedBy) -> Bool) {
        for call in calls where call.askedBy.map(asked) == true {
            if call.pendingApproval != nil { answer(call, decision: .deny) }
            interrupt(call)
        }
    }

    /// Talking to a colleague that needed your OK moved you to it; once it has answered you're back where you were.
    private func giveBackFocus(from target: Call) {
        defer { target.focusBackTo = nil }
        guard focusedID == target.id, let back = calls.first(where: { $0.id == target.focusBackTo }), back.inCall else { return }
        focus(back)
    }
}
