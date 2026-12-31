import Foundation
import AgentKit
import AgentKitACP
import LairCore
import LairMCP
import LairVoice
import Observation
import os

extension Room {
    func pressTalk() {
        switch readiness {
        case .ready: break
        case .loading: return show(hint: "Still getting the voices ready…")
        case .microphoneDenied, .failed: return show(hint: "Lair can't listen yet; see below.")
        }
        // Already listening for your answer: the key takes over, and letting go sends.
        if answering != nil, focused?.state == .listening { return answering = nil }
        // An agent waiting on your OK takes the answer, even if another one is in focus.
        if focused?.state != .waiting, let waiting = calls.first(where: { $0.state == .waiting }) {
            if waiting.askedBy != nil { waiting.focusBackTo = focusedID }
            focus(waiting)
        }
        guard let call = focused else { return show(hint: "Add an agent in Settings first.") }
        releaseHold()
        if !call.inCall { summon(call) }
        // Talking over the agent cuts it off.
        if call.pendingApproval == nil, call.state == .speaking || call.state == .thinking {
            interrupt(call)
            call.lines.append(.init(role: .info, text: phrase(.youCutIn, in: call)))
        }
        guard call.state == .ready || call.state == .waiting else { return }
        if call.guest, call.question == nil { return show(hint: "\(call.agent.name) listens only when it asks you something.") }
        guard openMicrophone(for: call) else { return }
        // An OK is still part of what the other agent asked.
        if !call.awaitsYou { call.utterance = .init(askerHungUp: call.utterance?.askerHungUp ?? false) }
        pauseReplay(of: call)
        speaker?.play(.listening)
        microphone.startCapture()
        call.state = .listening
    }

    /// A click instead of a held key: the first starts listening, the next sends.
    func toggleTalk() {
        if focused?.state == .listening { releaseTalk() } else { pressTalk() }
    }

    func releaseTalk() {
        guard let call = focused, call.state == .listening else { return }
        defer { closeMicrophoneIfUnused() }
        let samples = stopListening(to: call)
        guard samples.count >= minimumSpeech else {
            call.state = call.idle
            settle(call.utterance, in: call)
            return replayUnheard(call)
        }
        call.state = .thinking
        speaker?.play(.sent)
        if call.question != nil {
            Task { await hearReply(in: call, from: samples) }
        } else if call.pendingApproval != nil {
            sendAnswer(samples, in: call)
        } else {
            let utterance = call.utterance
            call.turn = Task { await reply(in: call, to: samples, utterance) }
        }
    }

    /// Lair knows who your words were for. A call they weren't for still belongs to the one it was opened for.
    func settle(_ utterance: Call.Utterance?, in call: Call) {
        // You may be talking again already.
        guard let current = call.utterance, current.id == utterance?.id else { return }
        call.utterance = nil
        if current.askerHungUp, call.openedFor != nil { hangUp(call) } else { closeMicrophoneIfUnused() }
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        if let transcriber { return try await transcriber(samples) }
        return try await voice.transcribe(samples, names: calls.map(\.agent.name))
    }

    /// Ties what you said to the request on screen now: by the time it's read, a click may have brought up the next one.
    @discardableResult func sendAnswer(_ samples: [Float], in call: Call) -> Task<Void, Never>? {
        guard let request = call.pendingApproval else { return nil }
        let turnID = call.turnID
        return Task { await hearAnswer(in: call, from: samples, to: request, turnID: turnID) }
    }

    private func hearAnswer(in call: Call, from samples: [Float], to request: ApprovalRequest, turnID: UUID?) async {
        func stillAsking() -> Bool { call.pendingApproval?.id == request.id && call.turnID == turnID }
        guard stillAsking() else { return }
        let heard = (try? await transcribe(samples)) ?? ""
        guard stillAsking() else { return }
        if SpokenAnswer.allowsAll(heard, language: call.agent.spokenLanguage) {
            allowAll(call)
        } else if let decision = SpokenAnswer.parse(heard, language: call.agent.spokenLanguage) {
            answer(call, decision: decision)
        } else {
            // Without a word from you, a question you haven't heard to the end is asked again.
            if !heard.isEmpty || call.unheard.isEmpty {
                if silent { show(hint: "Didn't catch that; say yes or no, or use the buttons.") }
                let again = phrase(.sayYesOrNo(canAlwaysAllow: request.canAlwaysAllow), in: call)
                (call.questionSpoken, call.unheard) = (again, [again])
            }
            call.state = .waiting
            replayUnheard(call)
        }
    }

    private func makeDetector() async -> VoiceModels.Detector? {
        if let detectorMaker { return await detectorMaker() }
        return await voice.detector(pause: sendingPause)
    }

    /// The microphone opens on its own after the agent speaks and sends once you've answered; silence closes it.
    /// Opening only after the voice has finished keeps the agent from hearing itself.
    @discardableResult func listenForAnswer(in call: Call) -> Task<Void, Never>? {
        guard listensForAnswers, !silent else { return nil }
        // A guest only hears an answer to what it asked.
        guard !call.guest || call.awaitsYou else { return nil }
        // A call opened for another agent only needs your OK, until you talk to it yourself.
        guard call.openedFor == nil || call.pendingApproval != nil else { return nil }
        if let listener {
            listener(call)
            return nil
        }
        let session = call.session as AnyObject?
        let (turnID, requestID, askedAt) = (call.turnID, call.pendingApproval?.id, call.questionSince)
        // Getting ready takes a moment: a click may have answered meanwhile, or the call ended.
        func stillWanted() -> Bool {
            (call.session as AnyObject?) === session && call.turnID == turnID
                && call.pendingApproval?.id == requestID && call.questionSince == askedAt
        }
        return Task {
            guard var detector = await makeDetector(), stillWanted(), readiness == .ready, call.id == focusedID,
                  call.state == .ready || call.state == .waiting, !microphone.isCapturing
            else { return }
            guard openMicrophone(for: call) else { return }
            speaker?.play(.yourTurn)
            microphone.startCapture()
            call.state = .listening
            let since = Date.now
            answering = Answering(callID: call.id, since: since)
            // Not a later one on the same call: you may leave and come back before this wakes up.
            @MainActor func stillListening() -> Bool {
                answering?.callID == call.id && answering?.since == since && call.state == .listening
            }
            let start = Self.clock.now
            var turn = FollowUp.Turn()
            while true {
                try? await Task.sleep(for: .milliseconds(250))
                guard stillListening(), call.id == focusedID,
                      let samples = try? microphone.captured(),
                      let next = try? await voice.listen(detector, to: samples),
                      stillListening()
                else { break }
                detector = next
                if detector.speaking { answering?.hearing = true }
                switch turn.update(speaking: detector.speaking, elapsed: Self.clock.now - start) {
                case .listen: continue
                case .send: return releaseTalk()
                case .giveUp:
                    _ = stopListening(to: call)
                    call.state = call.idle
                    closeMicrophoneIfUnused()
                }
                break
            }
            if answering?.since == since { answering = nil }
        }
    }

    /// Ends the recording on `call`, and its hands-free listen if it had one.
    @discardableResult func stopListening(to call: Call) -> [Float] {
        if answering?.callID == call.id { answering = nil }
        return (try? microphone.stopCapture()) ?? []
    }
}
