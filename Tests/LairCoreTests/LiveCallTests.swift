import LairCore
import Testing

struct LiveCallTests {
    private let start = ContinuousClock.now
    private var later: ContinuousClock.Instant { start + LiveCall.patience }

    private func open() -> LiveCall {
        var call = LiveCall()
        _ = call.pressTalk(agent: .offline, at: start)
        call.started(at: start)
        return call
    }

    private func muted() -> LiveCall {
        var call = open()
        call.toggleMute(at: start)
        return call
    }

    private func paused() -> LiveCall {
        var call = open()
        call.update(agent: .ready, hearing: false, at: later)
        return call
    }

    // MARK: What you always know

    @Test func noCallKeepsTheMicrophoneOff() {
        #expect(LiveCall().status(agent: .offline) == .noCall)
        #expect(LiveCall().microphone == .off)
    }

    /// An agent waiting for your OK is listened to, so you can say it.
    @Test(arguments: [CallState.ready, .listening, .waiting]) func listens(agent: CallState) {
        #expect(open().status(agent: agent) == .listening)
        #expect(open().microphone == .on)
    }

    @Test(arguments: [CallState.thinking, .speaking]) func staysOpenWhileTheAgentIsBusy(agent: CallState) {
        #expect(open().status(agent: agent) == .agentBusy)
        #expect(open().microphone == .on)
    }

    @Test(arguments: [CallState.ready, .thinking, .speaking, .waiting]) func mutedWhateverTheAgentDoes(agent: CallState) {
        #expect(muted().status(agent: agent) == .muted)
        #expect(muted().microphone == .muted)
    }

    @Test func pausedTurnsTheMicrophoneOff() {
        #expect(paused().status(agent: .ready) == .paused)
        #expect(paused().microphone == .off)
    }

    // MARK: The talk shortcut always does something

    @Test func shortcutStartsACall() {
        var call = LiveCall()
        #expect(call.pressTalk(agent: .offline) == .start)
        #expect(call.microphone == .off)
        call.started()
        #expect(call.status(agent: .ready) == .listening)
        #expect(call.microphone == .on)
    }

    /// Otherwise the microphone would be on with nobody on the line.
    @Test func aCallThatCouldntStartKeepsTheMicrophoneOff() {
        var call = LiveCall()
        #expect(call.pressTalk(agent: .offline) == .start)
        call.update(agent: .offline, hearing: false)
        #expect(call.status(agent: .offline) == .noCall)
        #expect(call.microphone == .off)
        #expect(call.pressTalk(agent: .offline) == .start)
    }

    @Test func shortcutResumesAndListensAtOnce() {
        var call = paused()
        #expect(call.pressTalk(agent: .ready, at: later) == .resume)
        #expect(call.status(agent: .ready) == .listening)
        // The quiet before the pause doesn't count again.
        call.update(agent: .ready, hearing: false, at: later + .seconds(1))
        #expect(call.microphone == .on)
    }

    /// Muted wins over a busy agent: the press unmutes, and doesn't stop it.
    @Test(arguments: [CallState.ready, .speaking]) func shortcutUnmutes(agent: CallState) {
        var call = muted()
        #expect(call.pressTalk(agent: agent) == .unmute)
        #expect(call.microphone == .on)
    }

    @Test(arguments: [CallState.thinking, .speaking]) func shortcutCutsIn(agent: CallState) {
        var call = open()
        #expect(call.pressTalk(agent: agent) == .cutIn)
        #expect(call.microphone == .on)
    }

    /// With an OK pending, a press must not stop the agent that asked.
    @Test(arguments: [CallState.ready, .listening, .waiting]) func shortcutShowsItsListening(agent: CallState) {
        var call = open()
        #expect(call.pressTalk(agent: agent) == .showListening)
        #expect(call.microphone == .on)
    }

    // MARK: Mute

    @Test func muteTurnsOnAndOff() {
        var call = muted()
        call.toggleMute()
        #expect(call.microphone == .on)
    }

    @Test func muteNeverOpensTheMicrophone() {
        var none = LiveCall(), quiet = paused()
        none.toggleMute()
        quiet.toggleMute()
        #expect(none.status(agent: .offline) == .noCall)
        #expect(quiet.status(agent: .ready) == .paused)
    }

    @Test func aNewCallStartsUnmuted() {
        var call = muted()
        call.hangUp()
        #expect(call.pressTalk(agent: .offline) == .start)
        call.started()
        #expect(call.microphone == .on)
    }

    // MARK: Pause after a quiet spell

    @Test func pausesOnlyOnceTheTimeIsUp() {
        var call = open()
        call.update(agent: .ready, hearing: false, at: later - .seconds(1))
        #expect(call.microphone == .on)
        call.update(agent: .ready, hearing: false, at: later)
        #expect(call.microphone == .off)
    }

    @Test func talkingStartsTheQuietAgain() {
        var call = open()
        call.update(agent: .listening, hearing: true, at: later)
        call.update(agent: .ready, hearing: false, at: later + LiveCall.patience - .seconds(1))
        #expect(call.microphone == .on)
        call.update(agent: .ready, hearing: false, at: later + LiveCall.patience)
        #expect(call.microphone == .off)
    }

    /// The quiet starts when the agent is done, not when you last spoke.
    @Test(arguments: [CallState.thinking, .speaking, .waiting]) func neverPausesWhileTheAgentWorksOrWaits(agent: CallState) {
        var call = open()
        call.update(agent: agent, hearing: false, at: later)
        #expect(call.microphone == .on)
        call.update(agent: .ready, hearing: false, at: later + .seconds(1))
        #expect(call.microphone == .on)
    }

    @Test func aMutedCallPausesToo() {
        var call = muted()
        call.update(agent: .ready, hearing: false, at: later)
        #expect(call.status(agent: .ready) == .paused)
    }

    @Test func unmutingStartsTheQuietAgain() {
        var call = muted()
        call.toggleMute(at: later)
        call.update(agent: .ready, hearing: false, at: later + .seconds(1))
        #expect(call.microphone == .on)
    }

    /// Muting is a sign you're there.
    @Test func mutingStartsTheQuietAgain() {
        var call = open()
        call.toggleMute(at: later)
        call.update(agent: .ready, hearing: false, at: later + .seconds(1))
        #expect(call.microphone == .muted)
    }

    /// The press means you want to talk, so the mute from before the pause is gone.
    @Test func aCallPausedWhileMutedResumesUnmuted() {
        var call = muted()
        call.update(agent: .ready, hearing: false, at: later)
        #expect(call.pressTalk(agent: .ready, at: later) == .resume)
        #expect(call.microphone == .on)
    }

    // MARK: Hang up

    @Test func anAgentGoneOfflineEndsItFromAnyState() {
        for var call in [open(), muted(), paused()] {
            #expect(call.status(agent: .offline) == .noCall)
            call.update(agent: .offline, hearing: true, at: later)
            #expect(call.microphone == .off)
            #expect(call.status(agent: .ready) == .noCall)
        }
    }

    /// Even when the press comes before the next update.
    @Test func shortcutStartsAgainAfterTheAgentWentOffline() {
        for var call in [open(), muted(), paused()] {
            #expect(call.pressTalk(agent: .offline) == .start)
            #expect(call.microphone == .off)
            call.started()
            #expect(call.microphone == .on)
        }
    }

    @Test func hangingUpEndsItFromAnyState() {
        for var call in [open(), muted(), paused()] {
            call.hangUp()
            #expect(call.status(agent: .offline) == .noCall)
            #expect(call.microphone == .off)
        }
    }
}
