import LairCore
import Testing

struct AddressingTests {
    private let names = ["Claude", "Echo"]

    @Test func findsTheAgentNamedFirst() {
        let found = Addressing.split("Echo, check the backups.", names: names)
        #expect(found?.name == "Echo")
        #expect(found?.rest == "check the backups.")
    }

    @Test func ignoresCaseAndAGreeting() {
        #expect(Addressing.split("hey echo what's the weather", names: names)?.rest == "what's the weather")
        #expect(Addressing.split("Okay Claude. Run the tests", names: names)?.name == "Claude")
    }

    @Test func needsTheNameAloneAndSomethingAfterIt() {
        #expect(Addressing.split("Echoes fade in big rooms", names: names) == nil)
        #expect(Addressing.split("Echo.", names: names) == nil)
        #expect(Addressing.split("Echo's idea is better", names: names) == nil)
        #expect(Addressing.split("Echo\u{2019}s idea is better", names: names) == nil)
        #expect(Addressing.split("Ask Echo about it", names: names) == nil)
    }

    @Test func prefersTheLongestMatchingName() {
        let found = Addressing.split("Claude Code, fix the tests", names: ["Claude", "Claude Code"])
        #expect(found?.name == "Claude Code")
        #expect(found?.rest == "fix the tests")
    }

    @Test func ignoresEmptyNames() {
        #expect(Addressing.split(", hello", names: [""]) == nil)
    }

    @Test func hearsANameSpelledTheWayItSounds() {
        #expect(Addressing.split("Saige, check the backups", names: ["Sage"])?.name == "Sage")
        #expect(Addressing.split("Kloud. Run the tests", names: ["Claude"])?.name == "Claude")
        #expect(Addressing.split("Margot, lance les tests", names: ["Claude", "Margo"])?.name == "Margo")
        #expect(Addressing.name("Thibault", among: ["Claude", "Tibo"]) == "Tibo")
        #expect(Addressing.split("Copilote, lance les tests", names: ["Claude", "Copilot"])?.name == "Copilot")
        #expect(Addressing.name("Elliott", among: ["Claude", "Elliot"]) == "Elliot")
        #expect(Addressing.name("Abbott", among: ["Claude", "Abbot"]) == "Abbot")
        #expect(Addressing.split("Margot Martin, a customer, called", names: ["Margo"]) == nil)
    }

    @Test func aSoundAlikeNeedsACapitalAndAPause() {
        #expect(Addressing.split("Cloudy today, isn't it", names: ["Claude"]) == nil)
        #expect(Addressing.split("Cloud storage is cheap", names: ["Claude"]) == nil)
        #expect(Addressing.split("saige, check it", names: ["Sage"]) == nil)
    }

    // Heard on 2026-12-23, when every one of these went to the agent in focus instead.
    @Test func hearsANameWrittenAsOneWordInTwo() {
        #expect(Addressing.split("Open code, how are you?", names: ["Claude", "opencode"])?.name == "opencode")
        #expect(Addressing.split("Uh Open Code, how are you?", names: ["opencode"])?.rest == "how are you?")
        #expect(Addressing.split("open-code how are you?", names: ["opencode"])?.rest == "how are you?")
    }

    @Test func hearsANameWrittenAsTwoWordsInOne() {
        #expect(Addressing.split("OpenCode, how are you?", names: ["Open Code"])?.rest == "how are you?")
    }

    @Test func hearsANameSpelledLetterByLetter() {
        #expect(Addressing.split("B B X, wake up.", names: ["BBX"])?.rest == "wake up.")
        #expect(Addressing.split("B.B.X. Wake up.", names: ["BBX"])?.rest == "Wake up.")
        #expect(Addressing.split("BBX, wake up.", names: ["BBX"])?.rest == "wake up.")
    }

    @Test func hearsASoundAlikeInTwoWords() {
        #expect(Addressing.split("Lay Na. How was everything?", names: ["Lena"])?.name == "Lena")
    }

    @Test func aSoundAlikeInTwoWordsNeedsTwoCapitalsAndAPause() {
        #expect(Addressing.split("Cool it, and restart", names: ["Claude"]) == nil)
        #expect(Addressing.split("Lay na longer works there", names: ["Lena"]) == nil)
        #expect(Addressing.split("Lay Na longer works there", names: ["Lena"]) == nil)
    }

    @Test func piecesMustSpellTheWholeName() {
        #expect(Addressing.split("Open codes are listed below", names: ["opencode"]) == nil)
        #expect(Addressing.split("Open, code is ready", names: ["opencode"]) == nil)
        #expect(Addressing.split("Open the code", names: ["opencode"]) == nil)
        #expect(Addressing.split("Open code.", names: ["opencode"]) == nil)
    }

    @Test func skipsWhatPeopleSayBeforeAName() {
        for start in ["Uh ", "Uh, ", "Um, so ", "Well, ", "So ", "Hey, ", "Okay so ", "Euh, ", "Bon alors "] {
            #expect(Addressing.split(start + "Echo, check the backups.", names: names)?.rest == "check the backups.")
        }
        #expect(Addressing.split("Sometimes Echo, check it", names: names) == nil)
        #expect(Addressing.split("Uh.", names: names) == nil)
    }

    @Test func anAgentNamedLikeAFillerIsStillAnAgent() {
        let names = ["Ben", "Echo"]
        #expect(Addressing.split("Ben, run the tests", names: names)?.name == "Ben")
        #expect(Addressing.split("Uh, Ben, run the tests", names: names)?.name == "Ben")
        #expect(Addressing.split("Bon, Echo, run the tests", names: names)?.name == "Echo")
        #expect(Addressing.split("Ben, Echo, run the tests", names: ["Echo"])?.name == "Echo")
    }

    /// The name that covers the most of what you said wins, however it's cut.
    @Test func aShorterNameNeverTakesALongerOne() {
        for names in [["Open", "OpenCode"], ["OpenCode", "Open"]] {
            #expect(Addressing.split("Open, run the tests", names: names)?.name == "Open")
            let found = Addressing.split("Open code, run the tests", names: names)
            #expect(found?.name == "OpenCode" && found?.rest == "run the tests")
            #expect(Addressing.split("OpenCode, run the tests", names: names)?.name == "OpenCode")
            #expect(Addressing.split("Open the file", names: names)?.name == "Open")
        }
    }

    @Test func findsTheAgentANameMeans() {
        let names = ["Claude", "opencode", "Iris"]
        for (heard, name) in [("iris", "Iris"), ("open code", "opencode"), ("Cloud", "Claude"), (" Claude ", "Claude")] {
            #expect(Addressing.name(heard, among: names) == name)
        }
        for heard in ["Bob", "", "Iris and Claude", "Iris2"] { #expect(Addressing.name(heard, among: names) == nil) }
    }
}
