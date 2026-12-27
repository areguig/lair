import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import LairCore

struct BoxTests {
    @Test func markdownBecomesBlocks() {
        #expect(BoxMarkdown.blocks("""
            # Plan
            Two lines
            together.

            - one
            2. two

            | Name | Size |
            |------|-----:|
            | a \\| b | 3 |
            | short |

            ```Swift
            let x = 1

            let y = 2
            ```
            end
            """) == [
                .heading("Plan"), .text("Two lines\ntogether."), .item(mark: "•", text: "one"), .item(mark: "2.", text: "two"),
                .table(header: ["Name", "Size"], rows: [["a | b", "3"], ["short", ""]]),
                .code("let x = 1\n\nlet y = 2", language: "swift"), .text("end"),
            ])
    }

    @Test(arguments: [
        ("", []), ("```", [.code("", language: "")]), ("```diff\n-a\n+b", [.code("-a\n+b", language: "diff")]),
        ("| not a table", [.text("| not a table")]), ("| a |\n|---|", [.table(header: ["a"], rows: [])]),
        ("#hash", [.text("#hash")]), ("**open", [.text("**open")]), ("a\r\n\r\nb", [.text("a"), .text("b")]),
        ("<script>x</script>", [.text("<script>x</script>")]),
    ] as [(String, [Box.Block])])
    func brokenMarkdownStillShows(_ markdown: String, _ blocks: [Box.Block]) {
        #expect(BoxMarkdown.blocks(markdown) == blocks)
    }

    @Test func listsKeepTheirLevels() {
        func levels(_ markdown: String) -> [Int] {
            BoxMarkdown.blocks(markdown).compactMap { if case .item(_, _, let level) = $0 { level } else { nil } }
        }
        #expect(levels("- a\n  - b\n    - c\n- d") == [0, 1, 2, 0])
        #expect(levels("1. a\n   - b\n\n   - c\n2. d") == [0, 1, 1, 0])
        #expect(levels("* a\n\t* b\n\t\t* c\n\t* d") == [0, 1, 2, 1])
        #expect(levels("  - a\n  - b") == [0, 0])
        // Back between two levels: it belongs to the outer one.
        #expect(levels("- a\n    - b\n  - c") == [0, 1, 1])
        #expect(levels("- a\n  - b\ntext\n  - c") == [0, 1, 0])
    }

    @Test func quotesAndLines() {
        #expect(BoxMarkdown.blocks("> one\n>two\n>\n> three\nafter\n---\n***\n- a\n--") == [
            .quote("one\ntwo\n\nthree"), .text("after"), .line, .line, .item(mark: "•", text: "a"), .text("--"),
        ])
    }

    @Test func sixChoicesAtMost() {
        #expect(Box(choices: (1...8).map(String.init)).choices == ["1", "2", "3", "4", "5", "6"])
    }

    @Test func sayingAChoicePicksItButAskingAboutItDoesnt() {
        let box = Box(choices: ["Patch release", "Wait for the next one"])
        #expect(box.choice(in: "The second one.", language: .english) == "Wait for the next one")
        #expect(box.choice(in: "Go with patch release", language: .english) == "Patch release")
        #expect(box.choice(in: "The first?", language: .english) == nil)
        #expect(box.choice(in: "Tell me more", language: .english) == nil)
        #expect(box.choice(in: "La deuxième", language: .french) == "Wait for the next one")
        #expect(Box(markdown: "text").choice(in: "The second one", language: .english) == nil)
    }

    @Test func aTitleGivenAgainAsAHeadingShowsOnce() {
        #expect(Box(title: "Plan", markdown: "# Plan\n## Plan\ntext").blocks == [.heading("Plan"), .text("text")])
        #expect(Box(title: "Plan", markdown: "# Steps").blocks == [.heading("Steps")])
        #expect(Box(title: "Plan", markdown: "Plan").blocks == [.text("Plan")])
    }

    @Test func onlyAPictureFileIsAPicture() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "box-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = folder.appending(path: "wide.png"), text = folder.appending(path: "fake.png"), pipe = folder.appending(path: "pipe.png")
        let context = try #require(CGContext(data: nil, width: 3000, height: 1500, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let file = try #require(CGImageDestinationCreateWithURL(picture as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(file))
        try Data("not a picture".utf8).write(to: text)
        #expect(mkfifo(pipe.path, 0o600) == 0)

        let shown = try #require(Box.Picture(path: picture.path))
        #expect(shown.image.width == 1200 && shown.image.height == 600)
        for path in [text.path, pipe.path, folder.path, folder.appending(path: "gone.png").path, "wide.png", "https://example.com/a.png", ""] {
            #expect(Box.Picture(path: path) == nil, "\(path)")
        }
    }
}
