import Foundation

/// The options an agent offers with a question. Which one an answer means is for the agent to say: it gets your words as they are.
public enum Choices {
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
