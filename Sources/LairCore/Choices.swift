import Foundation

/// The options an agent offers with a question, and which one an answer, heard or typed, picks.
public enum Choices {
    private static let ordinals: [Language: [String: Int]] = [
        .english: [
            "1": 0, "one": 0, "first": 0, "2": 1, "two": 1, "second": 1, "3": 2, "three": 2, "third": 2,
            "4": 3, "four": 3, "fourth": 3, "5": 4, "five": 4, "fifth": 4, "6": 5, "six": 5, "sixth": 5,
        ],
        // No "un" or "une": they are articles far more often than numbers.
        .french: [
            "1": 0, "premier": 0, "première": 0, "2": 1, "deux": 1, "deuxième": 1, "second": 1, "seconde": 1,
            "3": 2, "trois": 2, "troisième": 2, "4": 3, "quatre": 3, "quatrième": 3, "5": 4, "cinq": 4,
            "cinquième": 4, "6": 5, "six": 5, "sixième": 5,
        ],
    ]

    /// What people say around a pick: "I'd go with … please", "je prends plutôt la …".
    private static let around: [Language: Set<String>] = [
        .english: Set(words("""
            the this that one option choice number answer i'm i'd i'll think say want would like prefer let's let us go going with \
            for take pick choose is it be right best better me my yes yeah yep ok okay sure so then well just maybe um uh please \
            thanks thank you
            """)),
        .french: Set(words("""
            le la l' ce c'est cette celui celle option choix numéro réponse je j'ai on moi pense dirais veux voudrais préfère \
            prends prendre choisis choisir vais va allez part pars partir pour sur avec est mieux bien plutôt oui ouais ok \
            d'accord alors donc bon euh ben peut être s'il te vous plaît stp merci
            """)),
    ]

    /// The choice the answer names ("blue", "go with blue"), or else the one its number points at ("the second one",
    /// "2", "la deuxième" in French). Only when that's all it says: "I see three choices" and "I don't want blue" pick
    /// nothing, and go to the agent as they were said.
    public static func pick(_ answer: String, from choices: [String], language: Language) -> String? {
        let said = words(answer), around = around[language]!
        guard !said.isEmpty else { return nil }
        if let exact = choices.first(where: { words($0) == said }) { return exact }
        let named = choices.filter { choice in
            let wanted = words(choice)
            guard !wanted.isEmpty, said.count >= wanted.count else { return false }
            return (0...(said.count - wanted.count)).contains {
                Array(said[$0..<$0 + wanted.count]) == wanted && (said[..<$0] + said[($0 + wanted.count)...]).allSatisfy(around.contains)
            }
        }
        if named.count == 1 { return named[0] }
        let numbered = ordinals[language]!
        // In "the second one" and "that one", "one" only stands for the choice; in "one second" and "option one", it counts.
        let pointing: Set = ["the", "this", "that", "right", "best", "better"]
        let counted = zip([""] + said, said).filter { !($1 == "one" && (numbered[$0] != nil || pointing.contains($0))) }.map { $1 }
        let numbers = Set(counted.compactMap { numbered[$0] })
        guard numbers.count == 1, let number = numbers.first, number < choices.count,
              counted.allSatisfy({ numbered[$0] != nil || around.contains($0) })
        else { return nil }
        return choices[number]
    }

    /// "Red, green or blue." ("rouge, vert ou bleu."), said after a question that doesn't already name them.
    public static func spoken(_ choices: [String], after question: String, language: Language) -> String? {
        guard choices.count > 1 else { return nil }
        let asked = words(question)
        guard !choices.allSatisfy({ choice in words(choice).allSatisfy(asked.contains) }) else { return nil }
        return choices.dropLast().joined(separator: ", ") + (language == .french ? " ou " : " or ") + choices.last! + "."
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
