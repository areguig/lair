import Foundation

/// Reads the Markdown an answer needs: headings, lists, tables, fenced code and text. Anything else stays text.
enum BoxMarkdown {
    static func blocks(_ markdown: String) -> [Box.Block] {
        var blocks: [Box.Block] = [], paragraph: [String] = []
        func endParagraph() {
            if !paragraph.isEmpty { blocks.append(.text(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        while let raw = lines.popFirst() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                endParagraph()
                blocks.append(code(language: line.dropFirst(3), from: &lines))
            } else if line.hasPrefix("|"), let rule = lines.first, isRule(rule) {
                endParagraph()
                lines.removeFirst()
                blocks.append(table(header: cells(line), from: &lines))
            } else if line.isEmpty {
                endParagraph()
            } else if let block = heading(line) ?? item(line) {
                endParagraph()
                blocks.append(block)
            } else {
                paragraph.append(line)
            }
        }
        endParagraph()
        return blocks
    }

    private static func heading(_ line: String) -> Box.Block? {
        line.wholeMatch(of: /#{1,6}\s+(.+)/).map { .heading(String($0.1)) }
    }

    private static func item(_ line: String) -> Box.Block? {
        if let bullet = line.wholeMatch(of: /[-*+]\s+(.+)/) { return .item(mark: "•", text: String(bullet.1)) }
        return line.wholeMatch(of: /(\d+)[.)]\s+(.+)/).map { .item(mark: "\($0.1).", text: String($0.2)) }
    }

    /// Up to the closing fence, or to the end when there is none.
    private static func code(language: Substring, from lines: inout ArraySlice<String>) -> Box.Block {
        let body = lines.prefix { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        lines = lines.dropFirst(body.count + 1)
        return .code(body.joined(separator: "\n"), language: language.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// Every row is as wide as the header, so the columns line up.
    private static func table(header: [String], from lines: inout ArraySlice<String>) -> Box.Block {
        let body = lines.prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }
        lines = lines.dropFirst(body.count)
        let blank = Array(repeating: "", count: header.count)
        return .table(header: header, rows: body.map { Array((cells($0) + blank).prefix(header.count)) })
    }

    /// The line between a table's header and its rows, such as `|---|--:|`.
    private static func isRule(_ line: String) -> Bool {
        line.contains("-") && line.contains("|") && line.allSatisfy { "|-: \t".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var line = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "\u{0}")
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("|") { line.removeLast() }
        return line.components(separatedBy: "|")
            .map { $0.replacingOccurrences(of: "\u{0}", with: "|").trimmingCharacters(in: .whitespaces) }
    }
}
