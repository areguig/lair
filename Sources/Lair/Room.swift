import AppKit
import Foundation
import AgentKitACP
import LairCore
import LairMCP
import LairVoice
import Observation
import os

/// The agents, the shared voice models, and push-to-talk routed to the focused agent.
/// Only the focused agent speaks; the others work silently and announce themselves in one line.
@Observable @MainActor final class Room {
    enum Readiness: Equatable {
        case loading, ready, microphoneDenied, failed(String)
    }

    var readiness = Readiness.loading
    /// How far the voices are while they load; nil otherwise.
    var voiceProgress: VoiceModels.Progress?
    /// Models each agent offered on its last call, offered again in Settings.
    private(set) var knownModels: [String: [String]] = [:]
    /// Thinking levels each agent offered on its last call, for Settings.
    private(set) var knownThinking: [String: [String]] = [:]
    /// The other choices each agent offered on its last call, such as how it asks for approval, for Settings.
    private(set) var knownOptions: [String: [AgentOption]] = [:]
    /// A short-lived line under the agent's name, for a key press that can't do anything yet.
    private(set) var hint: String?
    var calls: [Call]
    var focusedID: String
    /// Listening for your reply on its own, after the agent spoke.
    struct Answering: Equatable {
        let callID: String
        let since: Date
        /// You've started talking, so the wait is over.
        var hearing = false
    }

    /// Settable so snapshots can stage it.
    var answering: Answering?
    /// Off in General settings: you always press the key.
    @ObservationIgnored var listensForAnswers: Bool
    /// How long a silence ends your reply when no key is held.
    @ObservationIgnored private(set) var sendingPause: SendingPause
    /// How long a call stays open with nothing going on; nil is for ever.
    @ObservationIgnored private var quietMinutes: Int?
    /// Lair writes instead of speaking; set from the config, the panel's menu or by voice.
    private(set) var silent: Bool
    /// The sentence being said now by the agent in focus, for the island's read-along caption.
    var speaking: String?
    /// Silent mode: the call whose answer the island keeps showing for a reading time after its turn.
    private(set) var holding: String?
    @ObservationIgnored private var holdTask: Task<Void, Never>?
    @ObservationIgnored private var sounds: SoundSettings
    /// Where "Continue at keyboard" opens the agent's CLI.
    @ObservationIgnored var keyboardTerminal: KeyboardHandoff.Terminal

    @ObservationIgnored let voice = VoiceModels()
    /// Writes down a spoken yes or no in place of `voice`, so tests can hold it.
    @ObservationIgnored var transcriber: (([Float]) async throws -> String)?
    /// Makes a sentence's audio in place of `voice`, so tests can hold it.
    @ObservationIgnored var synthesizer: ((String) async throws -> [Float])?
    /// Lasts as long as what's playing in place of `speaker`, so tests can hold it.
    @ObservationIgnored var playback: (() async -> Void)?
    /// Listens for your reply in place of the microphone, so tests can tell when it would open.
    @ObservationIgnored var listener: ((Call) -> Void)?
    /// Readies the voice detector in place of `voice`, so tests can hold it.
    @ObservationIgnored var detectorMaker: (() async -> VoiceModels.Detector?)?
    @ObservationIgnored let microphone: any VoiceInput
    @ObservationIgnored private(set) var speaker: Speaker?
    /// Drives the orb instead of the live microphone and speaker, for the demo video.
    @ObservationIgnored var meterOverride: LevelMeter?
    /// The login shell's environment; settable so snapshots can stage which agents are installed.
    var environment: [String: String]?

    /// Whether a preset's program is found on your login shell's PATH; unknown until that PATH is read.
    func isInstalled(_ preset: AgentPreset) -> Bool? {
        environment.map { preset.isInstalled(path: $0["PATH"]) }
    }
    /// Whether a program is found on your login shell's PATH; unknown until that PATH is read.
    func isInstalled(program: String) -> Bool? {
        environment.map { AgentPreset.isInstalled(program, path: $0["PATH"]) }
    }
    @ObservationIgnored let notifier = ApprovalNotifier()
    /// Whether an agent may ask another when you tell it to, and the server it does it through.
    @ObservationIgnored var agentsAskEachOther: Bool
    /// Whether agents may open the box; without the island there's nowhere to show it.
    @ObservationIgnored var agentsShowThings: Bool
    @ObservationIgnored weak var callLink: CallLink?
    @ObservationIgnored private var hintTask: Task<Void, Never>?

    /// Shortest press that counts as speech, in 16 kHz samples.
    let minimumSpeech = 16_000 / 3

    init(config: LairConfig, microphone: any VoiceInput = Microphone()) {
        self.microphone = microphone
        calls = config.enabledAgents.map(Call.init)
        focusedID = config.enabledAgents.first?.id ?? ""
        listensForAnswers = config.listensForAnswers
        agentsAskEachOther = config.agentsAskEachOther != false
        agentsShowThings = config.agentsCanShowThings
        sendingPause = config.sendingPause
        quietMinutes = config.quietMinutes
        silent = config.isSilent
        sounds = config.soundSettings
        keyboardTerminal = config.keyboardTerminal
        guestSettings = config.guests
        // The voice engine is a child process: it doesn't end with the app on its own.
        let voice = voice
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            voice.stopSpeech()
        }
    }

    /// Never nobody while anyone's in the room: a stale id falls back to the first call.
    var focused: Call? { calls.first { $0.id == focusedID } ?? calls.first }

    /// Takes a new config without dropping calls: an agent in a call keeps it, and its model, folder or address
    /// apply from its next call; removed or turned-off agents are hung up.
    func apply(_ config: LairConfig) {
        let next = config.enabledAgents.map { agent in
            guard let call = calls.first(where: { $0.id == agent.id }) else { return Call(agent: agent) }
            if call.agent.model != agent.model { call.model = nil }
            if call.agent.thinking != agent.thinking, !call.inCall { call.thinking = nil }
            call.agent = agent
            return call
        }
        for call in calls where !call.stranger && !next.contains(where: { $0 === call }) {
            // A removed agent whose session is still connected stays, as that session.
            if let visitor = call.visitor {
                call.agent.kind = .guest
                call.agent.id = "guest-" + visitor.id
            } else if call.inCall {
                hangUp(call)
            }
        }
        calls = next + calls.filter(\.stranger)
        if !calls.contains(where: { $0.id == focusedID }) { focusedID = calls.first?.id ?? "" }
        listensForAnswers = config.listensForAnswers
        agentsAskEachOther = config.agentsAskEachOther != false
        agentsShowThings = config.agentsCanShowThings
        if !agentsShowThings { for call in calls { call.box = nil } }
        sendingPause = config.sendingPause
        quietMinutes = config.quietMinutes
        sounds = config.soundSettings
        keyboardTerminal = config.keyboardTerminal
        speaker?.sounds = sounds
        update(silent: config.isSilent)
        if guestSettings != config.guests {
            guestSettings = config.guests
            if config.guests == nil { for call in calls where call.visitor != nil { dismiss(call) } }
        }
    }

    func start() async {
        notifier.onAnswer = { [weak self] id, decision in
            guard let call = self?.calls.first(where: { $0.pendingApproval?.id == id }) else { return }
            self?.answer(call, decision: decision)
        }
        notifier.onOpen = { [weak self] id in
            guard let call = self?.calls.first(where: { $0.pendingApproval?.id == id || $0.id == id }) else { return }
            self?.focus(call)
        }
        notifier.onReply = { [weak self] id, text in
            guard let call = self?.calls.first(where: { $0.id == id && $0.questionText != nil }) else { return }
            self?.answerQuestion(of: call, with: text)
        }
        await notifier.setUp()
        environment = await LoginShell.environment()
        await prepare()
    }

    /// Looks for calls and guests gone quiet, for as long as the app runs.
    func sweep(every interval: Duration = .seconds(30)) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            dismissIdleGuests()
            hangUpQuietCalls()
        }
    }

    /// Microphone access and the voice models; run again by "Try again" after a failure.
    func prepare() async {
        readiness = .loading
        guard await Microphone.requestAccess() else {
            readiness = .microphoneDenied
            return
        }
        defer { voiceProgress = nil }
        do {
            try await voice.load(warmUpVoice: calls.first?.agent.voice ?? Voices.defaultName()) { progress in
                // A report that lands after loading ended is stale.
                Task { @MainActor in if self.readiness == .loading { self.voiceProgress = progress } }
            }
            if speaker == nil {
                let speaker = try Speaker()
                speaker.sounds = sounds
                self.speaker = speaker
            }
            readiness = .ready
        } catch {
            readiness = .failed("Couldn't load the voices: \(error.localizedDescription)")
        }
    }

    func show(hint text: String) {
        hint = text
        hintTask?.cancel()
        hintTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { hint = nil }
        }
    }

    func toggle(_ call: Call) {
        if call.guest { return dismiss(call) }
        focus(call)
        if call.atKeyboard != nil { return takeBackByHand(call) }
        if call.inCall { hangUp(call) } else { summon(call) }
    }

    /// The hang-up shortcut ends the call in focus; with none there, it ends your other calls. It never starts one.
    func pressHangUp() {
        Self.log.notice("hang-up shortcut: \(self.focused?.inCall == true ? "the call in focus" : "the other calls", privacy: .public)")
        if let call = focused, call.inCall { return toggle(call) }
        for call in calls where call.inCall && !call.guest { hangUp(call) }
    }

    func hangUpQuietCalls() {
        guard let minutes = quietMinutes else { return }
        let cutoff = Date.now - TimeInterval(minutes * 60)
        for call in calls where call.isQuiet(since: cutoff) {
            // It still has another agent's answer to tell you.
            if calls.contains(where: { $0.askedBy?.callID == call.id }) { continue }
            let conversation = call.conversation.flatMap { $0.belongs(to: call.agent) ? $0 : nil }
            hangUp(call, withOpened: false)
            call.paused = conversation
            let next = conversation == nil ? "The next call starts a new conversation." : "Talk to go on where you left off."
            call.lines.append(.init(role: .info, text: "Hung up after \(minutes) min of quiet. \(next)"))
        }
    }

    /// Hands the floor to `call`; the agent that was speaking goes on working silently.
    func focus(_ call: Call) {
        call.unread = false
        guard call.id != focusedID else { return }
        releaseHold()
        defer { replayUnheard(call) }
        if let previous = focused {
            // What you told it so far is sent; half an answer isn't.
            if previous.state == .listening, answering?.callID != previous.id, !previous.awaitsYou {
                releaseTalk()
            } else if previous.state == .listening {
                stopListening(to: previous)
                previous.state = previous.idle
                closeMicrophoneIfUnused()
            }
            pauseReplay(of: previous)
            // Its words may still play after it moved on, as when you click an OK.
            if previous.state == .speaking || speaking != nil { stopSpeaking() }
            if previous.state == .speaking { previous.state = previous.silenced }
        }
        focusedID = call.id
        calls.removeAll { $0.stranger && !$0.inCall && $0 !== call }
    }

    /// Starts a call, or picks up a session that already exists: `reopening`, or the one a quiet spell hung up on.
    /// With `asker`, it's only to answer that call, so the microphone stays as it is.
    func summon(_ call: Call, reopening: String? = nil, for asker: Call? = nil) {
        guard readiness == .ready, !call.inCall else { return }
        guard !call.guest else { return }
        // A new session now would leave the one at the keyboard behind.
        if call.atKeyboard != nil, reopening == nil { return show(hint: atKeyboardHint(call)) }
        // A new attempt replaces the last setup problem instead of stacking another.
        call.lines.removeAll { $0.action == .openSettings }
        do {
            if asker == nil { try microphone.open() }
            try start(call, reopening: reopening)
            call.openedFor = asker?.id
        } catch let error as SetupError {
            report(in: call, .init(role: .problem, text: error.message(for: call.agent.name), action: .openSettings))
        } catch {
            report(in: call, .init(role: .problem, text: "Couldn't start \(call.agent.name): \(error.localizedDescription)",
                                    action: .openSettings))
        }
    }

    /// Opens the agent's session, new or picked up again.
    func start(_ call: Call, reopening: String? = nil) throws {
        let paused = reopening == nil ? call.paused.flatMap { $0.belongs(to: call.agent) ? $0.id : nil } : nil
        let reopening = reopening ?? paused
        call.prepareSession(reopening: reopening != nil)
        let tools = tools(for: call)
        let access = callLink?.access(for: call.id, to: tools)
        let session = try SessionMaker(environment: environment)
            .session(for: call.agent, model: call.model ?? call.agent.model, thinking: call.thinking,
                     prompt: callPrompt(for: call, tools: access == nil ? [] : tools),
                     promptWithoutTools: callPrompt(for: call, tools: []), reopening: reopening, tools: access)
        Self.log.notice("""
            \(call.id, privacy: .public): call started, \(call.agent.kind.rawValue, privacy: .public) \
            model \(call.model ?? call.agent.model ?? "default", privacy: .public)\(reopening == nil ? "" : ", going on with a conversation", privacy: .public)
            """)
        let earlier = paused == nil ? [] : call.lines
        connect(call, to: session)
        if paused != nil { call.lines = earlier + [.init(role: .info, text: "Going on where you left off")] }
    }

    /// Puts `session` on the line and follows what it reports.
    func connect(_ call: Call, to session: any AgentSession) {
        call.thinkingNextCall = nil
        call.session = session
        call.details = nil
        call.models = []
        (call.conversation, call.paused) = (nil, nil)
        // Settings can change before the agent gives the id.
        let agent = call.agent
        Task {
            guard let id = await session.resumableID, call.session as AnyObject? === session as AnyObject else { return }
            call.conversation = .init(id: id, with: agent)
        }
        Task {
            for await models in session.models where !models.isEmpty {
                call.models = models
                knownModels[call.id] = models
                knownThinking[call.id] = session.thinkingLevels
            }
        }
        Task { for await details in session.details { call.details = details } }
        Task { for await options in session.options { knownOptions[call.id] = options } }
        Task { for await turn in session.ownTurns { hear(turn, from: call) } }
        call.toolsKnown = (session as? AcpSession).map { session in
            Task {
                // It can't be given the tool, so Lair passes on what you ask of another agent.
                guard await !session.canUseServers, call.session as? AcpSession === session else { return }
                callLink?.revoke(call.id)
            }
        }
        // After the state change that freed the call has run its course.
        call.becameReady = { [weak self, weak call] in
            Task { @MainActor in
                if let self, let call { self.becameFree(call) }
            }
        }
        Task {
            for await problem in session.problems {
                report(in: call, .init(role: .problem, text: "\(call.agent.name): \(problem)"))
            }
        }
        call.lines = []
        call.state = .ready
    }

    /// What the agent still has to say comes first, then the keyboard if you asked for it.
    func becameFree(_ call: Call) {
        playWaitingTurn(in: call)
        handOffIfAsked(call)
    }

    /// A problem line, with its sound so it's noticed with the panel closed.
    func report(in call: Call, _ line: Call.Line) {
        Self.log.error("\(call.id, privacy: .public): \(line.text, privacy: .public)")
        call.lines.append(line)
        speaker?.play(.problem)
    }

    /// Hermes agents keep the identity they already have; local agents get their name and soul.
    private func callPrompt(for call: Call, tools: Set<AgentTool>) -> String {
        let agent = call.agent
        return VoicePrompt.forCall(name: agent.name, soul: Souls.standard.soul(for: agent.id),
                            others: calls.filter { !$0.guest }.map(\.agent.name).filter { $0 != agent.name },
                            askable: tools.contains(.askAgent) ? colleagues(of: call).map {
                                .init(name: $0.agent.name, role: $0.agent.role, folder: $0.agent.directory)
                            } : [], showsBox: tools.contains(.box),
                            answers: agent.answers ?? .normal, language: agent.spokenLanguage)
            + VoicePrompt.start(agent.spokenLanguage)
    }

    /// `withOpened`: also ends the calls opened to answer this one. After a quiet spell they end on their own.
    func hangUp(_ call: Call, withOpened: Bool = true) {
        stopAllColleagues(of: call)
        // Cleared first: two calls can each have been opened for the other.
        (call.askedBy, call.openedFor, call.utterance) = (nil, nil, nil)
        for opened in calls where withOpened && opened.openedFor == call.id {
            if opened.utterance != nil { opened.utterance?.askerHungUp = true } else { hangUp(opened) }
        }
        callLink?.revoke(call.id)
        call.approvalsWaiting = []
        dropUnheard(of: call)
        if call.pendingApproval != nil { answer(call, decision: .deny) }
        resolveQuestion(of: call, with: nil)
        call.context = []
        (call.conversation, call.paused) = (nil, nil)
        call.box = nil
        call.keyboardNext = false
        call.ownTurnsWaiting = []
        call.turn?.cancel()
        if holding == call.id { releaseHold() }
        call.session?.stop()
        call.session = nil
        if call.state == .speaking || call.id == focusedID && speaking != nil { stopSpeaking() }
        // Other calls keep the microphone open; this one's capture must still end.
        if call.state == .listening { stopListening(to: call) }
        call.state = .offline
        call.unread = false
        closeMicrophoneIfUnused()
    }

    /// Keeps the island on `call`'s answer for as long as it takes to read.
    func hold(_ call: Call, answer: String) {
        releaseHold()
        holding = call.id
        holdTask = Task {
            try? await Task.sleep(for: ReadingTime.duration(for: answer))
            if !Task.isCancelled { holding = nil }
        }
    }

    /// You spoke, a new turn began or the floor moved: the island goes back to its usual rhythm.
    func releaseHold() {
        holdTask?.cancel()
        holdTask = nil
        holding = nil
    }

    /// Cuts the voice off and forgets the sentence it was on.
    func stopSpeaking() {
        speaker?.stop()
        speaking = nil
    }

    /// From the panel's menu, Settings' switch or a voice command; kept in the config.
    func setSilent(_ on: Bool) {
        guard on != silent else { return }
        update(silent: on)
        saveSilent?(on)
    }

    /// Going silent mid-answer ends the voice; the turn goes on and finishes as it would have.
    private func update(silent on: Bool) {
        guard on != silent else { return }
        silent = on
        guard on else { return }
        stopSpeaking()
        for call in calls where call.state == .speaking {
            call.state = call.silenced
        }
    }

    /// Opened whenever Lair starts listening, not when a call or question starts: an answer elsewhere can close it
    /// in between. Opening an open microphone does nothing.
    func openMicrophone(for call: Call) -> Bool {
        do {
            try microphone.open()
            return true
        } catch {
            report(in: call, .init(role: .problem, text: "Can't listen: \(error.localizedDescription)"))
            return false
        }
    }

    /// Guests hold no call of their own: the microphone is only needed for a question, or for a call you're in.
    var needsMicrophone: Bool {
        calls.contains { $0.visitor != nil ? $0.question != nil : $0.inCall && ($0.openedFor == nil || $0.utterance != nil || $0.state == .listening) }
    }

    func closeMicrophoneIfUnused() {
        if !needsMicrophone { microphone.close() }
    }

    /// What the orb follows: your voice while it listens, its own while it speaks.
    func meter(for call: Call) -> LevelMeter? {
        switch call.state {
        case .listening: meterOverride ?? microphone.meter
        case .speaking: meterOverride ?? speaker?.meter
        default: nil
        }
    }

    static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "lair", category: "turn")

    static let clock = ContinuousClock()

    // MARK: Guests, agents on this Mac that joined over MCP

    /// Who spoke last and when, so a new voice says who it is.
    @ObservationIgnored var lastVoice: (id: String, at: Date)?

    /// The guest server's settings, from the config; nil while it's off.
    @ObservationIgnored var guestSettings: GuestSettings?

    /// Saves a new agent in the config and returns it with its id; set by the app.
    @ObservationIgnored var saveAgent: ((AgentConfig) -> AgentConfig?)?
    /// Saves silent mode in the config; set by the app.
    @ObservationIgnored var saveSilent: ((Bool) -> Void)?
}
