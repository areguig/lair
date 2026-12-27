import Foundation

/// Everything you can say that Lair acts on itself: the page in Settings and docs/voice.md are both written from this
/// list, and the tests check that each sentence does what it says here.
public struct VoiceGuide: Sendable {
    public struct Section: Sendable, Identifiable {
        public let title: String
        public var note: String?
        public let entries: [Entry]
        public var id: String { title }
    }

    public struct Entry: Sendable, Identifiable {
        public let does: String
        public let sentences: [String]
        let action: Action
        public var id: String { does }
    }

    /// What the sentences of an entry must be understood as.
    enum Action: Equatable, Sendable {
        case talk, passOn, allowAll
        case answer(ApprovalDecision)
        case command(VoiceCommand)
    }

    public let sections: [Section]
    /// What there would be to say with more agents.
    public let missing: String?

    /// The examples use the first two of `agents`, so they can be said as they are. With fewer than two there is nobody to
    /// switch to or pass work on to: those sections are left out, and `missing` says why.
    /// `canAsk`: whether agents may ask each other, which Settings can turn off.
    public init(language: Language, agents: [String], canAsk: Bool = true) {
        var names: [String] = []
        for name in agents.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        where !name.isEmpty && !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { names.append(name) }
        let pair = names.count > 1 ? (names[0], names[1]) : nil
        missing = pair == nil ? "With a second agent, you can also switch between them and pass work on by voice." : nil
        func entry(_ does: String, _ action: Action, _ english: [String], _ french: [String]) -> Entry? {
            let sentences = language == .french ? french : english
            return sentences.isEmpty ? nil : Entry(does: does, sentences: sentences, action: action)
        }
        let between = pair.map { name, other in [
            Section(title: "Switch agents", entries: [
                entry("Talks to \(other), and calls it if needed", .talk,
                      ["\(other), how are you?", "Hey \(other), check the backups"],
                      ["\(other), comment ça va ?", "Bon, \(other), vérifie les sauvegardes"]),
            ].compactMap(\.self)),
            Section(title: "Pass work on", note: !canAsk ? nil : """
                Or say it your way, such as “… and check with \(other)”. You stay with the agent you're talking to. If it can't ask, \
                like Hermes agents, \(other) answers you instead. Settings › General turns asking off.
                """, entries: [
                entry(canAsk ? "The agent you're talking to asks \(other) and tells you the answer"
                        : "\(other) answers you, knowing your last exchange", .passOn,
                      ["Ask \(other) to check it", "Tell \(other) to run the tests", "\(name), ask \(other) what it thinks"],
                      ["Demande à \(other) de vérifier", "Dis à \(other) de lancer les tests",
                       "\(name), demande à \(other) son avis"]),
            ].compactMap(\.self)),
        ] } ?? []
        sections = between + [
            Section(title: "When an agent needs your OK", entries: [
                entry("Allows it once", .answer(.allowOnce), ["Yes", "Sure", "Go ahead", "Do it"], ["Oui", "D'accord", "Vas-y"]),
                entry("Allows everything until the agent's turn ends", .allowAll,
                      ["Yes to all", "Allow everything"], ["Oui à tout", "Autorise tout"]),
                entry("Allows this kind of action from now on, if the agent offers it", .answer(.allowAlways),
                      ["Always", "Don't ask again"], ["Toujours", "Ne me demande plus"]),
                entry("Refuses", .answer(.deny), ["No", "Stop", "Cancel"], ["Non", "Refuse", "Annule"]),
            ].compactMap(\.self)),
            Section(title: "Model and thinking", note: "Hermes agents choose these themselves.", entries: [
                entry("Changes the model, by its name", .command(.model("opus")),
                      ["Switch to Opus", "Use Opus", "Go with Opus", "Change the model to Opus"],
                      ["Passe à Opus", "Passe sur Opus", "Bascule sur Opus", "Change de modèle pour Opus"]),
                entry("Thinks one level more", .command(.thinkMore),
                      ["Think harder", "Think more", "More thinking", "Think deeper", "Think hard"],
                      ["Réfléchis plus", "Réfléchis davantage", "Plus de réflexion"]),
                entry("Thinks one level less", .command(.thinkLess),
                      ["Think less", "Less thinking", "Stop overthinking"],
                      ["Réfléchis moins", "Moins de réflexion", "Arrête de trop réfléchir"]),
                entry("Thinks a little, to answer sooner", .command(.fast),
                      ["Go fast", "Fast mode", "Be quick", "Quick mode"], ["Mode rapide", "Sois rapide"]),
                entry("Thinks a lot", .command(.deep),
                      ["Go deep", "Deep mode", "Take your time"], ["Prends ton temps", "Mode réflexion", "Réfléchis à fond"]),
                entry("Sets a level by its name, such as low, medium, high or max", .command(.thinking("high")),
                      ["Set thinking to high", "Think high", "High effort"], []),
            ].compactMap(\.self)),
            Section(title: "Length of answers", note: "For this call. Settings › Agents has the usual length.", entries: [
                entry("Shorter", .command(.answers(.brief)),
                      ["Be brief", "Shorter answers", "Short answers"],
                      ["Sois bref", "Sois concis", "Réponses courtes", "Réponses brèves"]),
                entry("Longer", .command(.answers(.detailed)),
                      ["More detail", "More details", "Longer answers", "Be more detailed"],
                      ["Plus de détails", "Donne plus de détails", "Réponses détaillées", "Réponses plus longues"]),
                entry("Back to normal", .command(.answers(.normal)), ["Normal answers"], ["Réponses normales"]),
            ].compactMap(\.self)),
            Section(title: "Silent mode", entries: [
                entry("Writes instead of speaking", .command(.silent(true)),
                      ["Go silent", "Silent mode"], ["Mode silencieux", "Passe en mode silencieux", "Tais-toi"]),
                entry("Speaks again", .command(.silent(false)),
                      ["Speak again", "Talk to me again"], ["Reparle-moi", "Mode vocal"]),
            ].compactMap(\.self)),
            Section(title: "The box under the notch", note: "Only while it's open. To pick one of its choices, click it, or tell the agent which.", entries: [
                entry("Closes it", .command(.closeBox),
                      ["Close it", "Close that", "Close this", "Close the box", "Close that box", "Close this box", "Hide it", "Hide the box"],
                      ["Ferme-la", "Ferme ça", "Ferme la boîte", "Ferme cette boîte", "Fermer la boîte", "Cache-la", "Cache ça", "Cache la boîte"]),
            ].compactMap(\.self)),
        ]
    }

    public static let intro = """
        Say these on their own. “Be brief” is for Lair; “be brief about the migration” goes to the agent, like everything else you say.
        """

    /// docs/voice.md; `Lair --voice-guide docs/voice.md` writes it.
    public static var markdown: String {
        var text = "# What you can say\n\n\(intro)\n\nThe examples use two agents, Nova and Echo. In the app, "
            + "**⋯ › What you can say** shows them with your own agents' names.\n\nAn agent understands these in its own language, "
            + "set in Settings › Agents. Names and passing work on work in both.\n"
        for (language, title) in [(Language.english, "English"), (.french, "Français")] {
            text += "\n## \(title)\n"
            for section in VoiceGuide(language: language, agents: ["Nova", "Echo"]).sections {
                text += "\n### \(section.title)\n\n" + (section.note.map { $0 + "\n\n" } ?? "") + "| Say | What happens |\n|---|---|\n"
                for entry in section.entries {
                    text += "| \(entry.sentences.map { "“\($0)”" }.joined(separator: "<br>")) | \(entry.does) |\n"
                }
            }
        }
        return text
    }
}
