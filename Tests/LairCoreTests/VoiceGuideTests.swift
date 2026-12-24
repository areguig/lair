import Foundation
import Testing
@testable import LairCore

struct VoiceGuideTests {
    private func entries(_ language: Language, name: String = "Nova", other: String = "Echo") -> [VoiceGuide.Entry] {
        VoiceGuide(language: language, agents: [name, other]).sections.flatMap(\.entries)
    }

    /// In the order Lair tries them on a call.
    private func understood(_ sentence: String, _ language: Language, names: [String]) -> VoiceGuide.Action? {
        if let relay = Relay.parse(sentence, names: names) { return relay.target == names[1] ? .passOn : nil }
        if let found = Addressing.split(sentence, names: names) { return found.name == names[1] ? .talk : nil }
        return VoiceCommand.parse(sentence, language: language).map { .command($0) }
    }

    @Test(arguments: [Language.english, .french], [["Nova", "Echo"], ["Claude", "opencode"], ["BBX", "Open Code"]])
    func everySentenceDoesWhatTheListSays(_ language: Language, _ names: [String]) {
        for entry in entries(language, name: names[0], other: names[1]) {
            #expect(!entry.sentences.isEmpty)
            for sentence in entry.sentences {
                switch entry.action {
                case .answer(let decision):
                    #expect(!SpokenAnswer.allowsAll(sentence, language: language), "\(sentence)")
                    #expect(SpokenAnswer.parse(sentence, language: language) == decision, "\(sentence)")
                case .allowAll:
                    #expect(SpokenAnswer.allowsAll(sentence, language: language), "\(sentence)")
                default:
                    #expect(understood(sentence, language, names: names) == entry.action, "\(sentence)")
                }
            }
        }
    }

    @Test(arguments: [Language.english, .french]) func everyCommandPhraseIsInTheList(_ language: Language) {
        let listed = Set(entries(language).flatMap(\.sentences).map(VoiceCommand.key))
        #expect(Set(VoiceCommand.phrases(in: language).keys).subtracting(listed).isEmpty)
    }

    /// Alone, empty, or twice the same name: there is nobody else to talk to, so nobody is made up.
    @Test(arguments: [Language.english, .french], [["Nova"], [], ["Nova", " "], ["Nova", "nova"]])
    func withoutASecondAgentNothingNamesOne(_ language: Language, _ agents: [String]) {
        let guide = VoiceGuide(language: language, agents: agents)
        #expect(guide.missing != nil)
        #expect(guide.sections.first?.title == "When an agent needs your OK")
        for entry in guide.sections.flatMap(\.entries) {
            #expect(entry.action != .talk && entry.action != .passOn)
            #expect(!(entry.sentences + [entry.does]).contains { $0.contains("Echo") || $0.contains("Nova") })
        }
    }

    @Test func withTwoAgentsTheExamplesUseTheirNames() {
        let guide = VoiceGuide(language: .english, agents: ["Nova", "nova", "Sage", "Echo"])
        #expect(guide.missing == nil)
        #expect(guide.sections.prefix(2).map(\.title) == ["Switch agents", "Pass work on"])
        #expect(guide.sections[1].entries[0].sentences.contains("Nova, ask Sage what it thinks"))
    }

    @Test func askingEachOtherIsOnlyMentionedWhenItIsOn() {
        #expect(VoiceGuide(language: .english, agents: ["Nova", "Echo"]).sections[1].note?.contains("Echo") == true)
        #expect(VoiceGuide(language: .english, agents: ["Nova", "Echo"], canAsk: false).sections[1].note == nil)
        #expect(VoiceGuide(language: .english, agents: ["Nova", "Echo"], canAsk: false).sections[1].entries[0].does.hasPrefix("Echo answers you"))
    }

    @Test func theDocsPageMatchesTheList() throws {
        let page = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/voice.md").standardized
        #expect(try String(contentsOf: page, encoding: .utf8) == VoiceGuide.markdown,
                "Run: swift run Lair --voice-guide docs/voice.md")
    }
}
