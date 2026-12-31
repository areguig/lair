import Foundation
import AgentKitACP
import LairCore
import LairMCP
import LairVoice
import Observation
import os

extension Room {
    /// A line of Lair's own, in the language the call's agent speaks.
    func phrase(_ phrase: Phrase, in call: Call) -> String {
        phrase.text(in: call.agent.spokenLanguage)
    }

    /// Returns whether the sentence was queued for playback; only the focused agent is heard, the others once you
    /// switch to them.
    func say(_ sentence: String, in call: Call) async throws -> Bool {
        guard canSay(sentence) else { return false }
        // After what it's still catching you up on.
        await call.replay?.value
        if try await speak(sentence, in: call) { return true }
        if call.inCall, call.id != focusedID, !silent, !Task.isCancelled { call.unheard.append(sentence) }
        return false
    }

    private func canSay(_ sentence: String) -> Bool {
        !silent && !Speakable.text(sentence).isEmpty && (speaker != nil || synthesizer != nil)
    }

    /// `replaying`: it waits for the words before it to be heard, so until then it can still be dropped by itself.
    private func speak(_ sentence: String, in call: Call, replaying: Bool = false) async throws -> Bool {
        guard canSay(sentence), call.id == focusedID else { return false }
        let text = Speakable.text(sentence)
        let samples = if let synthesizer { try await synthesizer(text) } else {
            try await voice.speech(for: text, voice: call.agent.voice, language: call.agent.spokenLanguage)
        }
        if replaying { await waitUntilSpoken() }
        // Hung up or talked over while the sentence was being synthesized: `.speaking` would undo that.
        // Focus may have moved too.
        guard call.inCall, call.state != .listening, !silent, !Task.isCancelled, call.id == focusedID else { return false }
        // You can answer a question while it's being asked.
        call.state = call.awaitsYou ? .waiting : .speaking
        if replaying { call.replaying = true }
        speaker?.enqueue(samples) { [weak self, weak call] in
            if let self, let call, call.id == self.focusedID, call.state == .speaking { self.speaking = sentence }
        }
        return true
    }

    /// One line from a background agent, once the focused one has stopped talking.
    func announce(_ text: String, for call: Call) {
        guard !silent else { return }
        Task {
            await waitForTheFloor()
            guard !silent, let speaker, let samples = try? await voice.speech(for: text, voice: call.agent.voice, language: call.agent.spokenLanguage) else { return }
            guard !silent else { return }
            speaker.enqueue(samples)
        }
    }

    /// Speaks what the agent said in the background, once you switch to it and it isn't mid-turn.
    func replayUnheard(_ call: Call) {
        guard !silent else { return dropUnheard(of: call) }
        guard call.state == .ready || call.state == .waiting else {
            // Mid-turn, it speaks from here on; the earlier part stays in the transcript.
            if call.turnID != nil, !call.awaitsYou { dropUnheard(of: call) }
            return
        }
        // The one under way says what was added too.
        guard !call.unheard.isEmpty, call.replay == nil else { return }
        call.replay = Task {
            // One at a time: each stays in `unheard` until you've heard it all, so talking or looking away loses none.
            while !Task.isCancelled, call.id == focusedID, let sentence = call.unheard.first {
                _ = try? await speak(sentence, in: call, replaying: true)
                guard !Task.isCancelled, call.id == focusedID, call.state != .listening else { break }
                await waitUntilSpoken()
                guard !Task.isCancelled, call.id == focusedID else { break }
                call.replaying = false
                call.unheard.removeFirst()
            }
            guard !Task.isCancelled else { return }
            call.replay = nil
            guard call.id == focusedID else { return }
            if call.state == .speaking { call.state = call.silenced }
            // Not while its turn runs on, as after an OK you clicked.
            if call.turnID == nil || call.awaitsYou { listenForAnswer(in: call) }
        }
    }

    /// Cuts off what it's catching you up on or asking; the sentence you didn't hear to the end stays in `unheard`.
    /// So are the words before it, unless `finishingEarlierWords`.
    func pauseReplay(of call: Call, finishingEarlierWords: Bool = false) {
        guard let replay = call.replay else { return }
        replay.cancel()
        call.replay = nil
        if call.replaying || !finishingEarlierWords { stopSpeaking() }
        call.replaying = false
    }

    /// You answered, or it moved on: what it hadn't said yet stays in the transcript.
    func dropUnheard(of call: Call, finishingEarlierWords: Bool = false) {
        pauseReplay(of: call, finishingEarlierWords: finishingEarlierWords)
        call.unheard = []
    }

    /// You answered: the question isn't said any more, while what was queued ahead of it still is.
    func dropQuestion(of call: Call) {
        if call.replay != nil, let question = call.questionSpoken,
           let index = call.unheard.lastIndex(of: question), index > 0 {
            call.unheard.remove(at: index)
        } else {
            dropUnheard(of: call, finishingEarlierWords: true)
        }
        call.questionSpoken = nil
    }

    /// Until everything queued has been heard or cut off.
    func waitUntilSpoken() async {
        if let playback { await playback() } else { await speaker?.waitUntilDone() }
    }

    /// Until the focused agent has stopped talking and you've stopped answering.
    func waitForTheFloor() async {
        while let current = focused, current.state == .speaking || current.replay != nil || current.state == .listening || answering != nil {
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    /// Plays a group's sound once, so Settings can let you hear a change.
    func preview(sound group: SoundGroup) {
        speaker?.preview(group.preview)
    }

    /// Says a short line in `language`, so a voice can be tried before choosing it.
    func preview(voice: String, language: Language, name: String) {
        guard readiness == .ready, let speaker else { return }
        Task {
            guard let samples = try? await self.voice.speech(for: language.introduction(of: name), voice: voice, language: language) else { return }
            speaker.enqueue(samples)
        }
    }
}
