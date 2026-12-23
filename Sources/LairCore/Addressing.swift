import Foundation

/// Finds who a sentence is for when it opens with an agent's name: "Echo, check the backups".
public enum Addressing {
    public static func split(_ text: String, names: [String]) -> (name: String, rest: String)? {
        guard let (name, rest) = leadingName(in: withoutGreeting(text), names: names), !rest.isEmpty else { return nil }
        return (name, String(rest))
    }

    /// What people say before getting to the point, in either language: "Uh, so Echo, …".
    private static let openers: Set<String> = ["hey", "ok", "okay", "uh", "um", "hmm", "oh", "so", "well", "just",
                                               "euh", "hum", "bon", "ben", "alors", "donc"]

    static func withoutGreeting(_ text: String) -> Substring {
        var trimmed = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        while true {
            let word = trimmed.prefix { $0.isLetter }
            let rest = trimmed.dropFirst(word.count).drop { !$0.isLetter && !$0.isNumber }
            guard openers.contains(word.lowercased()), !rest.isEmpty else { return trimmed }
            trimmed = rest
        }
    }

    /// The name the text starts with and what follows it, punctuation dropped; `rest` may be empty.
    /// `midSentence`: after "ask", where a capitalized word is a name even without a comma after it.
    static func leadingName(in text: Substring, names: [String], midSentence: Bool = false)
        -> (name: String, rest: Substring)? {
        // Longest first, so "Claude Code, …" isn't taken for "Claude" with "Code, …" left over.
        for name in names.filter({ !$0.isEmpty }).sorted(by: { $0.count > $1.count })
        where text.lowercased().hasPrefix(name.lowercased()) {
            let after = text.dropFirst(name.count)
            // The name must stand alone: "Echoes fade…" is not addressed to Echo.
            // Nor is "Echo's idea is better".
            if goesOn(after) { continue }
            return (name, after.drop { !$0.isLetter && !$0.isNumber })
        }
        if let pieces = nameInPieces(in: text, names: names) { return pieces }
        // Speech recognition spells a name the way it sounds: "Saige" for Sage, "Cloud" for Claude.
        // Only a capitalized word counts, and at the start only before a pause: "Cloudy today" isn't Claude.
        let word = text.prefix { $0.isLetter }
        let after = text.dropFirst(word.count)
        if word.count >= 3, word.first?.isUppercase == true, after.first?.isNumber != true,
           midSentence || startsWithAPause(after),
           let name = names.first(where: { !$0.contains(" ") && soundKey($0) == soundKey(word) }) {
            return (name, after.drop { !$0.isLetter && !$0.isNumber })
        }
        // …or in two words, "Lay Na" for Lena. Both need a capital, or "Cool it, …" would be Claude.
        guard after.first == " " else { return nil }
        let second = after.dropFirst().prefix { $0.isLetter }
        let end = after.dropFirst(1 + second.count)
        guard word.first?.isUppercase == true, second.first?.isUppercase == true, startsWithAPause(end),
              let name = names.first(where: { !$0.contains(" ") && soundKey($0) == soundKey(word + second) })
        else { return nil }
        return (name, end.drop { !$0.isLetter && !$0.isNumber })
    }

    /// The word before `text` isn't finished: "Echo" in "Echoes" or "Echo's".
    private static func goesOn(_ text: Substring) -> Bool {
        text.first.map { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "\u{2019}" } == true
    }

    private static func startsWithAPause(_ text: Substring) -> Bool {
        text.first.map(",.!?:;".contains) == true
    }

    /// A name whose letters are all there, cut in other places: "open code" for opencode, "OpenCode" for Open Code,
    /// "B B X" or "B.B.X." for BBX.
    private static func nameInPieces(in text: Substring, names: [String]) -> (name: String, rest: Substring)? {
        let squeezed = names.map { ($0, $0.lowercased().filter { $0.isLetter || $0.isNumber }) }
            .filter { !$0.1.isEmpty }.sorted { $0.1.count > $1.1.count }
        for (name, letters) in squeezed {
            var rest = text, heard = ""
            while true {
                let word = rest.prefix { $0.isLetter || $0.isNumber }
                heard += word.lowercased()
                rest = rest.dropFirst(word.count)
                guard !word.isEmpty, letters.hasPrefix(heard) else { break }
                if heard == letters, !goesOn(rest) { return (name, rest.drop { !$0.isLetter && !$0.isNumber }) }
                // Pieces are a space or a hyphen apart; only letters said one by one take a full stop.
                if word.count == 1, rest.first == "." { rest = rest.dropFirst() }
                if rest.first == " " || rest.first == "-" { rest = rest.dropFirst() }
            }
        }
        return nil
    }

    /// Soundex, with the first letter coded like the rest so C and S or K sound alike.
    static func soundKey(_ word: some StringProtocol) -> String {
        let codes: [Character: Character] = [
            "b": "1", "f": "1", "p": "1", "v": "1",
            "c": "2", "g": "2", "j": "2", "k": "2", "q": "2", "s": "2", "x": "2", "z": "2",
            "d": "3", "t": "3", "l": "4", "m": "5", "n": "5", "r": "6",
        ]
        let letters = word.lowercased().filter(\.isLetter)
        guard let first = letters.first else { return "" }
        var key = String(codes[first] ?? first)
        var last = codes[first]
        for letter in letters.dropFirst() {
            // H and W don't separate two of the same sound; vowels do.
            if letter == "h" || letter == "w" { continue }
            let code = codes[letter]
            if let code, code != last { key.append(code) }
            last = code
        }
        return String(key.prefix(4)).padding(toLength: 4, withPad: "0", startingAt: 0)
    }
}
