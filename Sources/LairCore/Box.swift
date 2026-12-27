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
        /// `mark` is "•" or the item's number.
        case item(mark: String, text: String)
        case code(String, language: String)
        case table(header: [String], rows: [[String]])
    }

    public static let mostChoices = 6

    public init(title: String = "", markdown: String = "", picture: Picture? = nil, choices: [String] = []) {
        self.title = title
        blocks = BoxMarkdown.blocks(markdown)
        self.picture = picture
        self.choices = Array(choices.prefix(Self.mostChoices))
    }

    /// Whether what you said picks one of the choices. A question about one doesn't.
    public func isAnswered(by said: String, language: Language) -> Bool {
        !said.contains("?") && Choices.pick(said, from: choices, language: language) != nil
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
