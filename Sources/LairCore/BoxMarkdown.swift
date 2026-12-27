import Foundation

/// Reads the Markdown an answer needs: headings, lists, tables, quotes, fenced code, lines and text. Anything else stays text.
enum BoxMarkdown {
    static func blocks(_ markdown: String) -> [Box.Block] {
        var blocks: [Box.Block] = [], paragraph: [String] = []
        /// How far each list open now is indented, outermost first.
        var lists: [Int] = []
        func endParagraph() {
            if !paragraph.isEmpty { blocks.append(.text(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        while let raw = lines.popFirst() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let isItem = Self.isItem(line)
            if !isItem, !line.isEmpty, indent(raw) == 0 { lists = [] }
            if line.hasPrefix("```") {
                endParagraph()
                blocks.append(code(language: line.dropFirst(3), from: &lines))
            } else if line.hasPrefix("|"), let rule = lines.first, isRule(rule) {
                endParagraph()
                lines.removeFirst()
                blocks.append(table(header: cells(line), from: &lines))
            } else if line.isEmpty {
                endParagraph()
            } else if line.hasPrefix(">") {
                endParagraph()
                blocks.append(quote(first: line, from: &lines))
            } else if line.wholeMatch(of: /-{3,}|\*{3,}|_{3,}/) != nil {
                endParagraph()
                blocks.append(.line)
            } else if isItem {
                endParagraph()
                lists.removeAll { $0 >= indent(raw) }
                blocks.append(item(line, level: lists.count))
                lists.append(indent(raw))
            } else if let block = heading(line) {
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

    private static func isItem(_ line: String) -> Bool { line.wholeMatch(of: /([-*+]|\d+[.)])\s+.+/) != nil }

    private static func item(_ line: String, level: Int) -> Box.Block {
        let mark = line.prefix { !$0.isWhitespace }
        return .item(mark: mark.first!.isNumber ? "\(mark.dropLast())." : "•",
                     text: line.dropFirst(mark.count).trimmingCharacters(in: .whitespaces), level: level)
    }

    private static func indent(_ line: String) -> Int {
        line.prefix(while: \.isWhitespace).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func quote(first: String, from lines: inout ArraySlice<String>) -> Box.Block {
        let rest = lines.map { $0.trimmingCharacters(in: .whitespaces) }.prefix { $0.hasPrefix(">") }
        lines = lines.dropFirst(rest.count)
        return .quote(([first] + rest).map { $0.drop { $0 == ">" }.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n").trimmingCharacters(in: .newlines))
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
