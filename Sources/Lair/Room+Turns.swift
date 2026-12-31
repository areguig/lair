import Foundation
import AgentKitACP
import LairCore
import LairMCP
import LairVoice
import Observation
import os

extension Room {
    func reply(in call: Call, to samples: [Float], _ utterance: Call.Utterance? = nil) async {
        defer { settle(utterance, in: call) }
        let start = Self.clock.now
        let prompt: String
        do {
            prompt = try await transcribe(samples)
        } catch {
            guard !Task.isCancelled else { return }
            report(in: call, .init(role: .problem, text: "Couldn't make out what you said: \(error.localizedDescription)"))
            call.state = .ready
            return replayUnheard(call)
        }
        guard !Task.isCancelled else { return }
        guard !prompt.isEmpty else {
            call.state = .ready
            return replayUnheard(call)
        }
        dropUnheard(of: call)
        guard await knowsWhoAsks(prompt, in: call) else { return }
        if pass(prompt, from: call, speech: samples.count, start: start) { return }
        // "Echo, …" while talking to Claude goes to Echo.
        let others = calls.filter { $0.id != call.id && !$0.guest }
        if let (name, rest) = Addressing.split(prompt, names: others.map(\.agent.name)),
           let target = others.first(where: { $0.agent.name == name }) {
            call.state = .ready
            focus(target)
            if !target.inCall { summon(target) }
            guard target.inCall else { return }
            guard target.state == .ready else {
                target.lines.append(.init(role: .info, text: phrase(.busy(agent: name), in: target)))
                return
            }
            // Now, not in its turn: `call` may end before that, and those opened for it too.
            target.openedFor = nil
            target.state = .thinking
            target.turn = Task { await converse(in: target, prompt: rest, speech: samples.count, start: start) }
            return
        }
        // "Switch to Opus", "think harder": for Lair, not for the agent.
        if let command = VoiceCommand.parse(prompt, language: call.agent.spokenLanguage), command != .closeBox || call.box != nil {
            call.openedFor = nil
            call.lines.append(.init(role: .you, text: prompt))
            await run(command, in: call)
            if call.inCall { call.state = .ready }
            return
        }
        call.openedFor = nil
        settle(utterance, in: call)
        await converse(in: call, prompt: prompt, speech: samples.count, start: start)
    }

    /// Who asks depends on whether the agent takes tools, which it says only as its session opens: "Ask Echo…" waits for
    /// that. Returns whether the call is still the one you spoke in.
    private func knowsWhoAsks(_ text: String, in heard: Call) async -> Bool {
        guard let relay = Relay.parse(text, names: calls.filter { !$0.guest }.map(\.agent.name)) else { return true }
        let session = heard.session as AnyObject?
        let source = relay.source.map(call(named:)) ?? heard
        // Again if it was called anew meanwhile: the new session has its own answer.
        var known: Task<Void, Never>?
        while let next = source?.toolsKnown, next != known {
            await next.value
            known = next
        }
        return !Task.isCancelled && heard.inCall && heard.session as AnyObject? === session
    }

    /// "Ask Echo to check it", or "Nova, ask Claude what it thinks": the target answers, with the source's latest
    /// exchange as context, and the source hears what it said on its next turn. Only when the source can't ask by itself:
    /// otherwise you stay with it, however you word it. Returns whether `text` was passed on.
    func pass(_ text: String, from heard: Call, speech: Int, start: ContinuousClock.Instant) -> Bool {
        guard let relay = Relay.parse(text, names: calls.filter { !$0.guest }.map(\.agent.name)),
              let source = relay.source.map(call(named:)) ?? heard, let target = call(named: relay.target),
              source !== target, !canAsk(target, from: source)
        else { return false }
        if heard.state == .thinking { heard.state = .ready }
        let asked = source.lines.last { $0.role == .you }?.text
        let answered = source.lines.last { $0.role == .agent && !$0.text.isEmpty }?.text
        let passedOn = phrase(.passedOn(to: target.agent.name), in: source)
        source.lines.append(.init(role: .info, text: passedOn))
        focus(target)
        if !target.inCall { summon(target) }
        guard target.inCall else { return true }
        guard target.state == .ready else {
            target.lines.append(.init(role: .info, text: phrase(.busy(agent: target.agent.name), in: target)))
            return true
        }
        let from = phrase(.relayedFrom(agent: source.agent.name, withAnswer: answered != nil), in: target)
        target.lines.append(.init(role: .info, text: from))
        // Heard in the source's voice, so the hand-off isn't a silence.
        if speech > 0 { announce(phrase(.askingAgent(target.agent.name), in: source), for: source) }
        target.openedFor = nil
        target.state = .thinking
        let prompt = VoicePrompt.relay(relay.words, from: source.agent.name, asked: asked, answered: answered)
        let before = target.lines.count
        target.turn = Task {
            await converse(in: target, prompt: prompt, speech: speech, start: start,
                           shown: .init(role: .you, text: relay.words), typed: speech == 0)
            guard source.inCall, let answer = target.lines.dropFirst(before)
                .last(where: { $0.role == .agent && !$0.text.isEmpty })?.text else { return }
            source.context.append(VoicePrompt.relayed(relay.words, to: target.agent.name, answer: answer))
        }
        return true
    }

    private func call(named name: String) -> Call? {
        calls.first { !$0.guest && $0.agent.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The agent took a turn by itself, such as telling what its background work found.
    func hear(_ turn: AgentTurn, from call: Call) {
        guard call.inCall else { return }
        call.ownTurnsWaiting.append(turn)
        playWaitingTurn(in: call)
    }

    /// `listenAfter`: the agent has spoken to you, so Lair still listens even if this turn says nothing.
    func playWaitingTurn(in call: Call, listenAfter: Bool = false) {
        guard call.inCall, call.state == .ready, call.pendingApproval == nil, !call.ownTurnsWaiting.isEmpty else { return }
        let turn = call.ownTurnsWaiting.removeFirst()
        call.state = .thinking
        call.turn = Task {
            await play({ turn }, in: call, speech: 0, start: Self.clock.now, opening: .init(role: .info, text: phrase(.backWithNews, in: call)),
                       listenAfter: listenAfter)
        }
    }

    /// `shown` replaces the prompt in the transcript when the prompt isn't something you said.
    func converse(in call: Call, prompt: String, speech: Int, start: ContinuousClock.Instant,
                          shown: Call.Line? = nil, typed: Bool = false) async {
        guard let session = call.session else { return }
        let line = shown ?? .init(role: .you, text: prompt)
        // Your words make it your call; another agent's question or answer doesn't.
        if line.role == .you { call.openedFor = nil }
        call.lines.append(line)
        let sent = (call.context + [prompt]).joined(separator: "\n\n")
        call.context = []
        await play({ try session.ask(sent) }, in: call, speech: speech, start: start, typed: typed)
    }

    /// Speaks a turn as it comes, asked or the agent's own. `opening` heads an own turn once it says something;
    /// one with nothing to say passes silently.
    private func play(_ turn: () throws -> AgentTurn, in call: Call, speech: Int, start: ContinuousClock.Instant,
                      typed: Bool = false, opening: Call.Line? = nil, listenAfter: Bool = false) async {
        let turnID = UUID()
        call.turnID = turnID
        // Answering another agent: written down here, told to you by the one who asked.
        let unheard = call.askedBy != nil
        dropUnheard(of: call)
        releaseHold()
        Self.log.notice("\(call.id, privacy: .public): \(opening == nil ? "turn sent" : "agent took a turn of its own", privacy: .public)")
        // The agent spoke to you: listen a few seconds for your reply. Typed turns don't open the mic.
        var listenAfter = listenAfter
        var readAfter: String?
        defer {
            if call.inCall, call.turnID == turnID {
                speaking = nil
                call.turnID = nil
                call.state = .ready
                if let readAfter { hold(call, answer: readAfter) }
                if !call.ownTurnsWaiting.isEmpty {
                    playWaitingTurn(in: call, listenAfter: listenAfter)
                } else if listenAfter, !call.keyboardNext {
                    listenForAnswer(in: call)
                }
            }
        }
        let clock = Self.clock
        let heard: Duration? = clock.now - start
        var firstToken, firstAudio: Duration?
        defer {
            func ms(_ d: Duration?) -> Int { d.map { Int($0 / .milliseconds(1)) } ?? -1 }
            Self.log.notice("""
                \(call.id, privacy: .public): \(speech / 16) ms of speech; heard \(ms(heard)) ms, \
                first token \(ms(firstToken)) ms, first audio \(ms(firstAudio)) ms after release
                """)
        }
        do {
            // Text after an approval starts a new line, so the transcript reads in order.
            var answer: Int?
            var answered = false
            // Links and paths in <show> tags go to the screen, never to the voice.
            var stream = SpokenStream()
            func deliver(_ piece: SpokenStream.Piece, to line: Int?) async throws {
                if let line {
                    call.lines[line].shown += Shown.place(piece, after: call.lines[line].text)
                    call.lines[line].text += piece.text
                }
                guard !unheard else { return }
                for sentence in piece.sentences where try await say(sentence, in: call) && firstAudio == nil {
                    firstAudio = clock.now - start
                }
            }
            for try await reply in try turn() {
                guard !Task.isCancelled else { return }
                switch reply {
                case .activity(let activity):
                    logTool(activity, in: call)
                case .text(let delta):
                    if firstToken == nil { firstToken = clock.now - start }
                    if !answered, let opening {
                        call.lines.append(opening)
                    }
                    if answer == nil {
                        call.lines.append(.init(role: .agent, text: ""))
                        answer = call.lines.count - 1
                    }
                    let piece = stream.feed(delta, after: call.lines[answer!].text)
                    answered = true
                    try await deliver(piece, to: answer)
                case .approval(let request):
                    try await deliver(stream.finish(), to: answer)
                    answer = nil
                    // You may have cut in while its last words were being made: there's nothing to ask any more.
                    guard !Task.isCancelled, call.turnID == turnID else { return }
                    try await ask(call, to: request)
                }
            }
            // Cutting in ends the stream as if the turn were over; it was stopped, not silent.
            guard !Task.isCancelled, call.turnID == turnID else { return }
            try await deliver(stream.finish(), to: answer)
            if !answered, opening == nil {
                report(in: call, .init(role: .problem, text: phrase(.didntAnswer(agent: call.agent.name), in: call)))
            }
            if unheard { return }
            if call.id == focusedID {
                await waitUntilSpoken()
                if answered, !typed { listenAfter = true }
                if silent, answered { readAfter = call.lines.last { $0.role == .agent && !$0.text.isEmpty }?.text }
            } else if !Task.isCancelled {
                call.unread = true
                speaker?.play(.done)
                announce(phrase(.done(agent: call.agent.name), in: call), for: call)
            }
        } catch {
            // What it said before failing may still be playing; listening now, Lair would hear itself.
            listenAfter = false
            guard !Task.isCancelled else { return }
            if error is AgentStopped {
                let reason = AgentLog.firstLine(for: call.id).map { ": \($0)" } ?? "."
                report(in: call, .init(role: .problem, text: "\(call.agent.name) stopped\(reason)",
                                        action: .showLog(agentID: call.id)))
                hangUp(call)
            } else {
                report(in: call, .init(role: .problem, text: error.localizedDescription))
            }
        }
    }

    /// A tool's start and end, without its name: with ACP the name is often the command itself.
    private func logTool(_ activity: Activity, in call: Call) {
        switch activity {
        case .toolStarted: Self.log.notice("\(call.id, privacy: .public): tool started")
        case .toolFinished(_, _, let failed): Self.log.notice("\(call.id, privacy: .public): tool \(failed ? "failed" : "finished", privacy: .public)")
        default: break
        }
    }

    /// Puts the request in front of you on screen and out loud; the agent waits until `answer`.
    func ask(_ call: Call, to request: ApprovalRequest) async throws {
        // Lair's own tools: they only reach Lair, which checks what they may do.
        if CallServer.approvalTitles.contains(request.tool) { return try call.session?.answer(request, decision: .allowOnce) ?? () }
        if call.allowingAll || call.agent.approvals == .everything {
            return settle(request, in: call, decision: .allowOnce, verdict: .allowed(action: request.summary))
        }
        // One at a time: replacing the first would leave the agent waiting for it forever.
        guard call.pendingApproval == nil else { return call.approvalsWaiting.append(request) }
        call.pendingApproval = request
        releaseHold()
        Self.log.notice("\(call.id, privacy: .public): approval asked\(call.id == self.focusedID ? "" : " while not in focus", privacy: .public)")
        notifier.post(request, from: call.agent.name)
        speaker?.play(.needsYou)
        if call.id != focusedID {
            call.unread = true
            call.state = .waiting
            if !call.saidNeedsOK { announce(phrase(.needsOKElsewhere(agent: call.agent.name), in: call), for: call) }
            call.saidNeedsOK = true
            return
        }
        call.state = .waiting
        call.unheard.append(phrase(question(for: request, in: call), in: call))
        replayUnheard(call)
        await call.replay?.value
    }

    /// The same kind of action again in a turn is only "And another?"; a new kind is always named.
    func question(for request: ApprovalRequest, in call: Call) -> Phrase {
        defer { call.lastAsked = request.spoken }
        return call.lastAsked == request.spoken ? .anotherOK : .needsOK(action: request.spoken.lowercasedFirst)
    }

    /// The first answer wins, whether it comes by voice, the panel or the notification.
    func answer(_ call: Call, decision: ApprovalDecision) {
        guard let request = call.pendingApproval else { return }
        dropUnheard(of: call, finishingEarlierWords: true)
        call.pendingApproval = nil
        notifier.remove(request.id)
        // Clicked while Lair was listening for it: what you were saying isn't for the next request.
        if call.state == .listening {
            _ = try? microphone.stopCapture()
            call.state = .thinking
            closeMicrophoneIfUnused()
        }
        if answering?.callID == call.id { answering = nil }
        let decision = decision == .allowAlways && !request.canAlwaysAllow ? .allowOnce : decision
        settle(request, in: call, decision: decision, verdict: .approved(decision, action: request.summary))
        guard !call.approvalsWaiting.isEmpty else { return }
        let next = call.approvalsWaiting.removeFirst()
        // With everything allowed, the rest are answered now, in order.
        if call.allowingAll {
            for request in [next] + call.approvalsWaiting {
                settle(request, in: call, decision: .allowOnce, verdict: .allowed(action: request.summary))
            }
            call.approvalsWaiting = []
            return
        }
        let turnID = call.turnID
        Task {
            guard call.inCall, call.turnID == turnID else { return }
            try? await ask(call, to: next)
        }
    }

    /// Yes to this request and every other one until the turn ends.
    func allowAll(_ call: Call) {
        guard call.pendingApproval != nil else { return }
        call.allowingAll = true
        call.lines.append(.init(role: .info, text: phrase(.allowingAll, in: call)))
        answer(call, decision: .allowOnce)
    }

    private func settle(_ request: ApprovalRequest, in call: Call, decision: ApprovalDecision, verdict: Phrase) {
        call.lines.append(.init(role: .info, text: phrase(verdict, in: call)))
        Self.log.notice("\(call.id, privacy: .public): approval answered, \(String(describing: decision), privacy: .public)")
        do {
            try call.session?.answer(request, decision: decision)
            if call.state == .waiting { call.state = .thinking }
        } catch {
            report(in: call, .init(role: .problem, text: error.localizedDescription))
        }
    }

    func interrupt(_ call: Call) {
        Self.log.notice("\(call.id, privacy: .public): interrupted")
        pauseReplay(of: call)
        if call.id == focusedID { stopSpeaking() }
        stopColleagues(of: call, askedIn: call.turnID)
        call.askedBy = nil
        call.turnID = nil
        call.turn?.cancel()
        call.session?.interrupt()
        call.state = .ready
    }

    /// Changes the call's model or thinking level, from a voice command or the panel, and says what happened.
    func run(_ command: VoiceCommand, in call: Call) async {
        guard let session = call.session else { return }
        let local = call.agent.kind != .hermes
        let confirmation: String
        do {
            switch command {
            case .model(let said):
                let model = VoiceCommand.modelName(for: said, among: call.models)
                try session.setModel(model)
                call.model = model
                confirmation = phrase(.switchedModel(model), in: call)
            case .thinking(let level):
                confirmation = try setThinking(level, in: call, session: session)
            case .thinkMore, .thinkLess:
                guard let level = ThinkingLevels.step(command == .thinkMore ? 1 : -1, from: call.thinking, in: session.thinkingLevels)
                else { throw ChangeLater() }
                confirmation = try setThinking(level, in: call, session: session)
            case .fast, .deep:
                guard local else { throw ChangeLater() }
                confirmation = try setThinking(command == .fast ? "low" : "high", in: call, session: session)
            case .silent(let on):
                setSilent(on)
                confirmation = phrase(on ? .silentOn : .speakingAgain, in: call)
            case .answers(let level):
                // Only this call: the line goes out with the next turn, the config stays as it is.
                call.context.append(VoicePrompt.answers(level, language: call.agent.spokenLanguage))
                confirmation = phrase(.answers(level), in: call)
            case .closeBox:
                // You see it close: nothing to say.
                dismissBox(of: call)
                return
            }
        } catch is ChangeLater {
            confirmation = phrase(local ? .cantChangeDuringCall : .choosesItself(agent: call.agent.name), in: call)
        } catch {
            report(in: call, .init(role: .problem, text: error.localizedDescription))
            return
        }
        call.lines.append(.init(role: .info, text: confirmation))
        _ = try? await say(confirmation, in: call)
    }

    /// Thinking changes now when the agent allows it, otherwise from the next call.
    private func setThinking(_ level: String, in call: Call, session: any AgentSession) throws -> String {
        guard session.thinkingLevels.isEmpty || session.thinkingLevels.contains(level) else {
            throw AgentFailure(message: "\(call.agent.name) has no \(level) thinking level.")
        }
        do {
            try session.setThinking(level)
            call.thinking = level
            return phrase(.thinkingNow(level), in: call)
        } catch is ChangeLater where !session.thinkingLevels.isEmpty {
            call.thinkingNextCall = level
            return phrase(.thinkingNextCall(level), in: call)
        }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
