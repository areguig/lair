import Foundation

/// Reads a spoken yes, always or no in the agent's language. Anything unclear is nil, so nothing is ever approved by accident.
public enum SpokenAnswer {
    public static func parse(_ transcript: String, language: Language) -> ApprovalDecision? {
        guard let says = matcher(for: transcript) else { return nil }
        let vocabulary = vocabulary(for: language)
        // Checked first, so "no, don't do it" or "do not allow" never count as yes.
        // Before the negations, because "don't ask again" contains "don".
        if says(vocabulary.always) && !says(vocabulary.negations) { return .allowAlways }
        if says(vocabulary.no) { return .deny }
        return says(vocabulary.yes) ? .allowOnce : nil
    }

    /// "Yes to all": every request until the turn ends. A no anywhere in it, or a plain yes, never counts.
    public static func allowsAll(_ transcript: String, language: Language) -> Bool {
        guard let says = matcher(for: transcript) else { return false }
        let vocabulary = vocabulary(for: language)
        return says(vocabulary.all) && !says(vocabulary.no) && !says(vocabulary.negations)
    }

    /// Finds whole words, whatever the punctuation; nil when there are none.
    private static func matcher(for transcript: String) -> (([String]) -> Bool)? {
        let words = transcript.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        let text = " " + words.joined(separator: " ") + " "
        return { phrases in phrases.contains { text.contains(" \($0) ") } }
    }

    private struct Vocabulary {
        let always, all, no, yes: [String]
        /// Any of these takes "always" back ("never", "not always"), so it isn't approved by accident.
        let negations: [String]
    }

    private static func vocabulary(for language: Language) -> Vocabulary {
        switch language {
        case .english:
            Vocabulary(
                always: ["always", "don t ask again", "dont ask again", "don t ask me again", "dont ask me again"],
                all: ["yes to all", "yes for all", "yes all", "ok to all", "okay to all", "yes to everything", "all of them",
                      "allow all", "allow them all", "allow everything", "approve all", "approve them all", "approve everything"],
                no: ["no", "nope", "nah", "deny", "don", "dont", "not", "stop", "cancel", "never", "refuse", "reject"],
                yes: ["yes", "yeah", "yep", "yup", "sure", "allow", "approve", "ok", "okay", "go ahead", "do it",
                      "go for it", "absolutely", "please do"],
                negations: ["never", "not", "no"])
        case .french:
            Vocabulary(
                always: ["toujours", "ne me demande plus", "ne demande plus"],
                all: ["oui à tout", "oui a tout", "oui à tous", "oui pour tout", "oui pour tous", "ok pour tout",
                      "d accord pour tout", "autorise tout", "tout autoriser", "accepte tout"],
                no: ["non", "refuse", "annule", "jamais", "arrête", "arrete", "stop"],
                yes: ["oui", "ouais", "ok", "okay", "d accord", "vas y", "allez y", "autorise", "bien sûr"],
                negations: ["jamais", "pas", "non"])
        }
    }
}
