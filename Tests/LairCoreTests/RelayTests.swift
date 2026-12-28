import LairCore
import Testing

struct RelayTests {
    private let names = ["Claude", "Echo", "Nova"]

    @Test func passesOnFromTheNamedAgent() {
        let relay = Relay.parse("Nova, ask Claude what he thinks about this.", names: names)
        #expect(relay == Relay(source: "Nova", target: "Claude", words: "Nova, ask Claude what he thinks about this."))
    }

    @Test func passesOnFromTheAgentInFocusWhenNoneIsNamed() {
        #expect(Relay.parse("Ask Echo to do it", names: names)?.source == nil)
        #expect(Relay.parse("hey Claude, tell Echo to check the backups", names: names)?.target == "Echo")
        #expect(Relay.parse("Can you ask Echo whether the backups ran?", names: names)?.target == "Echo")
        #expect(Relay.parse("Claude, have Nova run the tests", names: names)?.target == "Nova")
    }

    @Test func needsAnotherAgentAndSomethingToPassOn() {
        #expect(Relay.parse("Claude, ask Claude to do it", names: names) == nil)
        #expect(Relay.parse("Ask Echo.", names: names) == nil)
        #expect(Relay.parse("Ask the team what they think", names: names) == nil)
        #expect(Relay.parse("Echoes, ask Nova", names: names) == nil)
        #expect(Relay.parse("What did Echo say?", names: names) == nil)
    }

    @Test func aRelayIsNotAnAddressedSentence() {
        #expect(Relay.parse("Echo, check the backups", names: names) == nil)
    }

    // Heard on 2026-10-29, when every one of these went to the first agent instead.
    @Test func passesOnWhatTheRecognizerActuallyHeard() {
        let names = ["Claude", "Sage", "Nova"]
        #expect(Relay.parse("Saige. Ask Nova about this.", names: names)?.source == "Sage")
        #expect(Relay.parse("Sage, asked Claude about this.", names: names)?.target == "Claude")
        #expect(Relay.parse("Sage, ask Cloud about teeth.", names: names)?.target == "Claude")
    }

    // Heard on 2026-12-23, when none of these was passed on.
    @Test func passesOnANameHeardInPieces() {
        let names = ["Claude", "opencode", "BBX"]
        #expect(Relay.parse("Ask open code to tell me a joke.", names: names)?.target == "opencode")
        #expect(Relay.parse("Open code, ask Claude what he thinks.", names: names)?.source == "opencode")
        #expect(Relay.parse("Uh just ask uh BBX joke.", names: names)?.target == "BBX")
        #expect(Relay.parse("Claude, can you please ask B B X about it?", names: names)?.target == "BBX")
        #expect(Relay.parse("Ask open code.", names: names) == nil)
        #expect(Relay.parse("Ask open source people about it", names: names) == nil)
    }

    @Test func passesOnToAndFromAnAgentNamedLikeAFiller() {
        let names = ["Ben", "Echo"]
        #expect(Relay.parse("Ask Ben to run the tests", names: names)?.target == "Ben")
        #expect(Relay.parse("Echo, just ask Ben to run the tests", names: names)?.target == "Ben")
        #expect(Relay.parse("Ben, ask Echo to run the tests", names: names)?.source == "Ben")
        #expect(Relay.parse("Ask open code to run the tests", names: ["Open", "OpenCode", "Echo"])?.target == "OpenCode")
    }

    @Test func passesOnInFrench() {
        #expect(Relay.parse("Demande à Echo ce qu'il en pense.", names: names)?.target == "Echo")
        #expect(Relay.parse("Nova, demande à Claude de vérifier.", names: names)
            == Relay(source: "Nova", target: "Claude", words: "Nova, demande à Claude de vérifier."))
        #expect(Relay.parse("Euh, dis à Echo de lancer les tests.", names: names)?.target == "Echo")
        #expect(Relay.parse("Tu peux demander à Echo si c'est prêt ?", names: names)?.target == "Echo")
        #expect(Relay.parse("Demande à l'équipe ce qu'elle en pense.", names: names) == nil)
    }

    @Test func aLowercaseWordAfterAskIsNotAName() {
        #expect(Relay.parse("ask cloud support about it", names: ["Claude"]) == nil)
    }
}

struct FollowUpTests {
    @Test func sendsOnceYouStopTalking() {
        var turn = FollowUp.Turn()
        #expect(turn.update(speaking: false, elapsed: .seconds(1)) == .listen)
        #expect(turn.update(speaking: true, elapsed: .seconds(2)) == .listen)
        #expect(turn.update(speaking: true, elapsed: .seconds(3)) == .listen)
        #expect(turn.update(speaking: false, elapsed: .seconds(4)) == .send)
    }

    @Test func givesUpWhenYouSayNothing() {
        var turn = FollowUp.Turn()
        #expect(turn.update(speaking: false, elapsed: .seconds(4)) == .listen)
        #expect(turn.update(speaking: false, elapsed: .seconds(5)) == .giveUp)
    }

    @Test func aShortNoiseIsNotAnAnswer() {
        var turn = FollowUp.Turn()
        #expect(turn.update(speaking: true, elapsed: .milliseconds(1_000)) == .listen)
        #expect(turn.update(speaking: false, elapsed: .milliseconds(1_200)) == .listen)
        #expect(turn.update(speaking: false, elapsed: .seconds(5)) == .giveUp)
    }

    @Test func waitsForYouWhileYouTalkPastThePatience() {
        var turn = FollowUp.Turn()
        #expect(turn.update(speaking: true, elapsed: .milliseconds(4_800)) == .listen)
        #expect(turn.update(speaking: true, elapsed: .seconds(6)) == .listen)
        #expect(turn.update(speaking: true, elapsed: .seconds(100)) == .listen)
        #expect(turn.update(speaking: true, elapsed: .seconds(120)) == .send)
    }
}

struct VoicePromptRelayTests {
    @Test func carriesTheWordsAndTheLatestExchange() {
        let prompt = VoicePrompt.relay("Nova, ask Claude what he thinks", from: "Nova",
                                       asked: "Should we cache it?", answered: "I'd cache it for an hour.")
        #expect(prompt.contains("\"Nova, ask Claude what he thinks\""))
        #expect(prompt.contains("The user: \"Should we cache it?\""))
        #expect(prompt.contains("Nova: \"I'd cache it for an hour.\""))
    }

    @Test func leavesOutContextThereIsNone() {
        #expect(!VoicePrompt.relay("ask Echo", from: "Claude", asked: nil, answered: nil).contains("context"))
    }
}
