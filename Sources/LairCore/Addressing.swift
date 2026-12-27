import Foundation

/// Finds who a sentence is for when it opens with an agent's name: "Echo, check the backups".
public enum Addressing {
    public static func split(_ text: String, names: [String]) -> (name: String, rest: String)? {
        guard let (name, rest) = leadingName(in: withoutGreeting(text, names: names), names: names), !rest.isEmpty else { return nil }
        return (name, String(rest))
    }

    /// The one of `names` that `heard` means, written, cut or sounding a little differently; nil if none does.
    public static func name(_ heard: String, among names: [String]) -> String? {
        let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        if let same = names.first(where: { $0.caseInsensitiveCompare(heard) == .orderedSame }) { return same }
        let found = leadingName(in: Substring(heard.prefix(1).uppercased() + heard.dropFirst()), names: names, midSentence: true)
        return found.flatMap { $0.rest.isEmpty ? $0.name : nil }
    }

    /// What people say before getting to the point, in either language: "Uh, so Echo, …".
    private static let openers: Set<String> = ["hey", "ok", "okay", "uh", "um", "hmm", "oh", "so", "well", "just",
                                               "euh", "hum", "bon", "ben", "alors", "donc"]

    /// An agent may be called Ben: a word that is one of `names` is never skipped.
    static func withoutGreeting(_ text: String, names: [String]) -> Substring {
        var trimmed = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        while true {
            let word = trimmed.prefix { $0.isLetter }
            let rest = trimmed.dropFirst(word.count).drop { !$0.isLetter && !$0.isNumber }
            guard openers.contains(word.lowercased()), !rest.isEmpty, spelledName(in: trimmed, names: names) == nil
            else { return trimmed }
            trimmed = rest
        }
    }

    /// The name the text starts with and what follows it, punctuation dropped; `rest` may be empty.
    /// `midSentence`: after "ask", where a capitalized word is a name even without a comma after it.
    static func leadingName(in text: Substring, names: [String], midSentence: Bool = false)
        -> (name: String, rest: Substring)? {
        if let spelled = spelledName(in: text, names: names) { return spelled }
        // Speech recognition spells a name the way it sounds: "Saige" for Sage, "Cloud" for Claude.
        // Only a capitalized word counts, and at the start only before a pause: "Cloudy today" isn't Claude.
        let word = text.prefix { $0.isLetter }
        let after = text.dropFirst(word.count)
        if word.count >= 3, word.first?.isUppercase == true, after.first?.isNumber != true,
           midSentence || startsWithAPause(after),
           let name = names.first(where: { !$0.contains(" ") && soundsLike($0, word) }) {
            return (name, after.drop { !$0.isLetter && !$0.isNumber })
        }
        // …or in two words, "Lay Na" for Lena. Both need a capital, or "Cool it, …" would be Claude.
        guard after.first == " " else { return nil }
        let second = after.dropFirst().prefix { $0.isLetter }
        let end = after.dropFirst(1 + second.count)
        guard word.first?.isUppercase == true, second.first?.isUppercase == true, startsWithAPause(end),
              let name = names.first(where: { !$0.contains(" ") && soundsLike($0, word + second) })
        else { return nil }
        return (name, end.drop { !$0.isLetter && !$0.isNumber })
    }

    /// A name written as it is, or with its letters cut in other places. The one that covers the most of the text wins,
    /// so neither "Claude Code, …" nor "Open code, …" is taken for Claude or Open with "code, …" left over.
    private static func spelledName(in text: Substring, names: [String]) -> (name: String, rest: Substring)? {
        let literal = names.filter { !$0.isEmpty }.sorted { $0.count > $1.count }.lazy
            .filter { text.lowercased().hasPrefix($0.lowercased()) }
            .map { (name: $0, after: text.dropFirst($0.count)) }
            // The name must stand alone: neither "Echoes fade…" nor "Echo's idea is better" is addressed to Echo.
            .first { !goesOn($0.after) }
            .map { (name: $0.name, rest: $0.after.drop { !$0.isLetter && !$0.isNumber }) }
        guard let pieces = nameInPieces(in: text, names: names) else { return literal }
        guard let literal else { return pieces }
        return pieces.rest.count < literal.rest.count ? pieces : literal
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

    /// Alike as they're written, or once the French ways of writing a final "o" are taken as one: "Copilote" for Copilot,
    /// "Margot" for Margo.
    private static func soundsLike(_ one: some StringProtocol, _ other: some StringProtocol) -> Bool {
        func withPlainO(_ word: some StringProtocol) -> String {
            word.lowercased().replacing(/(e?au(lt|ld|d|t|x)?|ot)$/, with: "o")
        }
        return soundKey(one) == soundKey(other) || soundKey(withPlainO(one)) == soundKey(withPlainO(other))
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
