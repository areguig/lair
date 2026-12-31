import LairCore
import LairMCP
import os

/// The box an agent can open under the notch.
extension Room {
    /// The tools an agent gets for its call; none when there's nobody to ask and the box is off.
    func tools(for call: Call) -> Set<AgentTool> {
        guard call.agent.kind == .acp else { return [] }
        var tools: Set<AgentTool> = []
        if !colleagues(of: call).isEmpty { tools.insert(.askAgent) }
        if agentsShowThings { tools.insert(.box) }
        return tools
    }

    /// Shows `box` and keeps it in the conversation. What comes back is for the agent.
    func open(_ box: Box, from callID: String) -> String {
        guard let call = calls.first(where: { $0.id == callID }), call.inCall else { return "The call has ended." }
        guard agentsShowThings else { return "The user turned the box off. Say it instead." }
        call.box = box
        call.lines.append(.init(role: .box, text: box.title, box: box))
        Self.log.notice("\(callID, privacy: .public): box opened")
        guard call.id == focusedID else { return "The user is with another agent, and sees the box when they come back to you." }
        let hidden = BoxView.firstHidden(in: box).map {
            " It doesn't all fit: the user has to scroll to see it from \"\($0.opening)\" on, so say there's more below."
        } ?? ""
        let next = switch (box.choices.isEmpty, box.input == nil) {
        case (true, true): "Say only the gist, in one short sentence."
        case (false, true): "Ask which one in a few words, without listing them, and end your turn: the user clicks one, or says it."
        case (true, false): "Ask for it in a few words, and end your turn: the user types it, or says it."
        case (false, false): "Ask in a few words, without listing the choices, and end your turn: the user clicks one, types, or says it."
        }
        return "The box is open.\(hidden) \(next)"
    }

    /// You closed the box, or answered in it. The agent hears of it with your next words.
    func dismissBox(of call: Call, _ end: VoicePrompt.BoxEnd = .closed) {
        guard let box = call.box else { return }
        call.box = nil
        call.context.append(VoicePrompt.boxClosed(box.title, end))
        let how = switch end {
        case .closed: "by you"
        case .clicked: "a choice was clicked"
        case .typed: "an answer was typed"
        }
        Self.log.notice("\(call.id, privacy: .public): box closed, \(how, privacy: .public)")
    }

    func closeBox(from callID: String) -> String {
        guard let call = calls.first(where: { $0.id == callID }), call.box != nil else { return "No box is open." }
        call.box = nil
        Self.log.notice("\(callID, privacy: .public): box closed, by the agent")
        return "The box is closed."
    }

    /// A clicked choice is your answer, as if you had said it.
    func choose(_ choice: String, in call: Call) { answerBox(of: call, with: choice, .clicked(choice)) }

    /// So is what you type: it reaches the agent letter for letter.
    func type(_ text: String, in call: Call) { answerBox(of: call, with: text, .typed) }

    private func answerBox(of call: Call, with words: String, _ end: VoicePrompt.BoxEnd) {
        guard call.inCall, call.box != nil, !call.awaitsYou else { return }
        dismissBox(of: call, end)
        // Now, not in its turn: you may hang up on the one it was opened for before that.
        call.openedFor = nil
        dropUnheard(of: call)
        if call.state == .listening {
            answering = nil
            _ = try? microphone.stopCapture()
        } else if call.state != .ready {
            interrupt(call)
        }
        call.state = .thinking
        speaker?.play(.sent)
        call.turn = Task { await converse(in: call, prompt: words, speech: 0, start: Self.clock.now) }
    }
}
