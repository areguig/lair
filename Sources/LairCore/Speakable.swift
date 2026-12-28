import Foundation

/// Strips markdown an agent may still send, so the voice doesn't read out symbols.
public enum Speakable {
    public static func text(_ markdown: String) -> String {
        var text = markdown
        // [label](url) → label
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        // List bullets and heading marks at the start of a line.
        text = text.replacingOccurrences(of: #"(?m)^\s*(#+|[-*+]|\d+\.)\s+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"[*_`~#>|]"#, with: "", options: .regularExpression)
        // A rule like "---" or a lone "…" has nothing to say, and the voice model fails on it.
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Numbers in words, in French only: its voices make noises instead of reading digits. The agent is told to write the rest,
    /// like units and references, the way it's said.
    public static func numbers(_ text: String, in language: Language) -> String {
        guard language == .french else { return text }
        var text = text
        // 1 250 is one number.
        text.replace(/\b\d{1,3}(?:[ \u{A0}\u{202F}]\d{3})+\b/) { $0.output.filter(\.isNumber) }
        text.replace(/(\d)\.(?=\d)/) { "\($0.1) point " }
        text.replace(/(\d),(?=\d)/) { "\($0.1) virgule " }
        // Without a comma, the voices say 51 51 as 51 51 51.
        text.replace(/(\d)[ \u{A0}\u{202F}](?=\d)/) { "\($0.1), " }
        // 10–15 is a range. A hyphen can mean anything: it stays, apart from the words, which have hyphens of their own.
        text.replace(/(\d)–(?=\d)/) { "\($0.1) à " }
        text.replace(/(\d)-(?=\d)/) { "\($0.1) - " }
        // 5G → 5 G, TS5151 → TS 5151
        text.replace(/(\d)(?=\p{L})|(\p{L})(?=\d)/) { "\($0.0) " }
        text.replace(/[0-9]+/) { frenchWords($0.output) }
        return text
    }

    /// Zeros in front count: 3,05 is not 3,5. A number too long to say, like an ID, is read digit by digit.
    private static func frenchWords(_ digits: Substring) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.numberStyle = .spellOut
        let zeros = digits.prefix { $0 == "0" }, number = digits.dropFirst(zeros.count)
        let parts = zeros.map(String.init) + (number.count > 15 ? number.map(String.init) : [String(number)])
        return parts.compactMap { Int($0) }.compactMap { formatter.string(from: $0 as NSNumber) }.joined(separator: " ")
    }

    /// A name said the way people say it: short lowercase names like "omp" are initials, spelled out.
    public static func name(_ name: String) -> String {
        guard name.count <= 4, name == name.lowercased(), name.allSatisfy(\.isLetter) else { return name }
        return name.uppercased().map(String.init).joined(separator: " ")
    }

    /// A space between two pieces of an answer that arrive glued, "night." then "Nothing": an agent sends each of its
    /// messages without one.
    public static func gap(after text: String, before next: String) -> String {
        guard let last = text.last, ".!?".contains(last), let first = next.first, first.isUppercase else { return "" }
        return " "
    }
}
