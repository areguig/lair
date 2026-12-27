import CoreGraphics
import Foundation
import ImageIO

/// What an agent shows in the box under the notch.
public struct Box: Hashable, Sendable {
    public let title: String
    public let blocks: [Block]
    public let picture: Picture?
    /// Options to pick from; the one you click is your answer.
    public let choices: [String]

    public enum Block: Hashable, Sendable {
        case heading(String)
        case text(String)
        /// `mark` is "•" or the item's number; `level` is 0 for the outermost list.
        case item(mark: String, text: String, level: Int = 0)
        case quote(String)
        case line
        case code(String, language: String)
        case table(header: [String], rows: [[String]])

        /// Its first words, to tell the agent which part it is.
        public var opening: String {
            let text = switch self {
            case .heading(let text), .text(let text), .item(_, let text, _), .quote(let text), .code(let text, _): text
            case .table(let header, _): header.joined(separator: " | ")
            case .line: "---"
            }
            let line = text.split(separator: "\n").first ?? ""
            return line.count > 50 ? line.prefix(50) + "…" : String(line)
        }
    }

    public static let mostChoices = 6

    public init(title: String = "", markdown: String = "", picture: Picture? = nil, choices: [String] = []) {
        self.title = title
        let blocks = BoxMarkdown.blocks(markdown)
        // Agents often give the title again as a heading.
        self.blocks = blocks.first == .heading(title) ? Array(blocks.dropFirst()) : blocks
        self.picture = picture
        self.choices = Array(choices.prefix(Self.mostChoices))
    }

    /// The choice that what you said picks, if any. A question about one doesn't.
    public func choice(in said: String, language: Language) -> String? {
        said.contains("?") ? nil : Choices.pick(said, from: choices, language: language)
    }

    /// A picture file on this Mac, read once, no larger than the box can show.
    public struct Picture: Hashable, Sendable {
        public let image: CGImage

        /// nil when there's no picture there. Only a plain file: reading a pipe or a device could wait forever.
        public init?(path: String) {
            let path = NSString(string: path).expandingTildeInPath
            guard path.hasPrefix("/") else { return nil }
            let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1200,
                  ] as CFDictionary)
            else { return nil }
            self.image = image
        }
    }
}
