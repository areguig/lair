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

    /// How people say a pick: what comes before the choice, and what may follow it. Regular expressions over lowercase
    /// words, so "I'd" is "i d". Word order matters: "it's the second one" picks, "is it the second one" asks.
    private struct Phrasing {
        /// "Uh, I'd go with".
        let lead: String
        /// "the", "the option".
        let naming: String
        /// "one, please".
        let tail: String
    }

    private static let phrasings: [Language: Phrasing] = [
        .english: Phrasing(
            lead: "((yes|yeah|yep|ok|okay|sure|so|then|well|just|maybe|um|uh|please|i think|i d say|i say|for me|my answer is) )*"
                + "((i|i d|i ll|i would|i will|let s|let us|we ll) (just )?(like|want|prefer|take|pick|choose|go with|go for) "
                + "|(i m|we re) going (with|for) |(go with|go for|take|pick|choose|it s|that s|make it) )?",
            naming: "((the|this|that) )?((option|choice|number|answer) )?",
            tail: "( (one|option|choice|answer))?( (is|looks|sounds) (right|best|better|good|fine))?( (then|please|thanks|thank you|for me))*"),
        .french: Phrasing(
            lead: "((oui|ouais|ok|d accord|alors|donc|bon|bah|ben|euh|et bien|plutôt|peut être|pour moi|moi|je pense|je dirais|je pense que) )*"
                + "((je|j|on) (prends|prend|prendrais|choisis|choisit|veux|voudrais|préfère|aime mieux|pars sur|part sur|partirais sur"
                + "|(vais|va) (prendre|choisir|partir sur)) |(prends|choisis|va pour|allez|partons sur|pars sur|c est|ce serait|ce sera) )?(plutôt )?",
            naming: "((le|la|l|cette) )?((option|choix|numéro|réponse) )?",
            tail: "( (option|choix|réponse))?( (est|c est) (bien|mieux|le mieux|la mieux))?( (alors|plutôt|merci|stp|pour moi|s il (te|vous) plaît))*"),
    ]

    /// The choice the answer names ("blue", "go with blue"), or else the one its number points at ("the second one",
    /// "2", "la deuxième" in French). Only when picking is all it does: "I see three choices", "I don't want blue" and
    /// "is blue better" pick nothing, and go to the agent as they were said.
    public static func pick(_ answer: String, from choices: [String], language: Language) -> String? {
        if choices.contains(answer) { return answer }
        let said = words(answer).joined(separator: " ")
        guard !said.isEmpty, !answer.contains("?") else { return nil }
        if let exact = choices.first(where: { words($0).joined(separator: " ") == said }) { return exact }
        let phrasing = phrasings[language]!
        func picks(_ name: String, naming: String = phrasing.naming) -> Bool {
            !name.isEmpty && said.range(of: "^\(phrasing.lead)\(naming)\(name)\(phrasing.tail)$", options: .regularExpression) != nil
        }
        let named = choices.filter { picks(words($0).joined(separator: " ")) }
        if named.count == 1 { return named[0] }
        // "That one" points at a choice without saying which; "option one" does.
        let numbers = ordinals[language]!.filter { picks($0.key, naming: $0.key == "one" ? "((option|choice|number|answer) )?" : phrasing.naming) }
        guard let number = numbers.first?.value, number < choices.count else { return nil }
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
