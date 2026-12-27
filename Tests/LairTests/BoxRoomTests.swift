import AgentKit
import AppKit
import Foundation
import LairCore
import LairMCP
import SwiftUI
import Synchronization
import Testing
@testable import Lair

@MainActor struct BoxRoomTests {
    /// Remembers what it was asked, and keeps its turn going until it's cut off.
    private final class Agent: AgentSession {
        private let heard = Mutex<[String]>([])
        private let answered = Mutex<[String]>([])
        private let cuts = Mutex(0)
        private let turn = Mutex<AsyncThrowingStream<AgentReply, Error>.Continuation?>(nil)
        var prompts: [String] { heard.withLock { $0 } }
        var answers: [String] { answered.withLock { $0 } }
        var interruptions: Int { cuts.withLock { $0 } }
        func ask(_ text: String) throws -> AgentTurn {
            heard.withLock { $0.append(text) }
            return AgentTurn { continuation in turn.withLock { $0 = continuation } }
        }
        func answer(_ request: ApprovalRequest, decision: ApprovalDecision) throws { answered.withLock { $0.append(request.id) } }
        func interrupt() { cuts.withLock { $0 += 1 }; stop() }
        func stop() { turn.withLock { $0?.finish() } }
    }

    private let room: Room
    private let agent = Agent()
    private var atlas: Call { room.calls[0] }
    private let box = Box(title: "Two ways", markdown: "Pick one", choices: ["Patch release", "Wait"])

    private static func config(_ edit: (inout LairConfig) -> Void = { _ in }) -> LairConfig {
        var config = LairConfig(agents: ["Atlas", "Iris"].map {
            AgentConfig(id: $0.lowercased(), name: $0, kind: .acp, voice: "anna", color: "#000000")
        })
        config.listenForAnswers = false
        edit(&config)
        return config
    }

    init() {
        room = Room(config: Self.config())
        room.connect(room.calls[0], to: agent)
    }

    private func wait(until done: () -> Bool) async {
        while !done(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
    }

    @Test func aNewBoxReplacesTheLastAndBothStayInTheConversation() {
        #expect(room.open(box, from: "atlas").contains("Ask which one"))
        let next = Box(title: "Code", markdown: "```\nx\n```")
        #expect(room.open(next, from: "atlas").contains("one short sentence"))
        #expect(atlas.box == next)
        #expect(room.closeBox(from: "atlas") == "The box is closed.")
        #expect(atlas.box == nil && room.closeBox(from: "atlas") == "No box is open.")
        #expect(atlas.lines.compactMap(\.box) == [box, next])
    }

    @Test func hangingUpClosesIt() {
        _ = room.open(box, from: "atlas")
        room.hangUp(atlas)
        #expect(atlas.box == nil)
        #expect(room.open(box, from: "atlas") == "The call has ended." && atlas.box == nil)
    }

    @Test func eachCallKeepsItsOwn() {
        room.connect(room.calls[1], to: Agent())
        room.focus(room.calls[1])
        #expect(room.open(box, from: "atlas").contains("another agent"))
        #expect(room.focusedID == "iris" && room.focused?.box == nil)
        room.focus(atlas)
        #expect(room.focused?.box == box)
    }

    @Test(.timeLimit(.minutes(1))) func aClickIsYourAnswer() async {
        _ = room.open(box, from: "atlas")
        room.choose("Wait", in: atlas)
        #expect(atlas.box == nil)
        await wait { !agent.prompts.isEmpty }
        #expect(agent.prompts == ["Wait"] && agent.interruptions == 0)
        #expect(atlas.lines.last { $0.role == .you }?.text == "Wait")
        room.hangUp(atlas)
    }

    @Test(.timeLimit(.minutes(1))) func aClickWhileItTalksCutsIn() async {
        atlas.turn = Task { await room.converse(in: atlas, prompt: "Compare them", speech: 0, start: Room.clock.now) }
        atlas.state = .thinking
        await wait { !agent.prompts.isEmpty }
        _ = room.open(box, from: "atlas")
        room.choose("Wait", in: atlas)
        await wait { agent.prompts.count == 2 }
        #expect(agent.prompts == ["Compare them", "Wait"] && agent.interruptions == 1)
        room.hangUp(atlas)
    }

    @Test func anApprovalComesFirstAndTheBoxComesBack() {
        _ = room.open(box, from: "atlas")
        atlas.state = .waiting
        atlas.pendingApproval = ApprovalRequest(id: "r", tool: "bash", summary: "make")
        let island = IslandView(room: room, model: IslandModel())
        #expect(island.shapeID == "approving atlas")
        room.choose("Wait", in: atlas)
        #expect(atlas.box == box && agent.prompts.isEmpty)
        room.answer(atlas, decision: .allowOnce)
        #expect(island.shapeID == "live atlas" && atlas.box == box)
    }

    @Test(arguments: ["open_box", "close_box"]) func itNeedsNoOK(_ tool: String) async throws {
        try await room.ask(atlas, to: ApprovalRequest(id: "own", tool: "mcp__laircall__\(tool)", summary: "x"))
        #expect(agent.answers == ["own"] && atlas.pendingApproval == nil)
        try await room.ask(atlas, to: ApprovalRequest(id: "shell", tool: "mcp__laircall_\(tool); rm -rf .", summary: "x"))
        #expect(atlas.pendingApproval?.id == "shell")
    }

    /// Says `words` to the agent, and waits until Lair or the agent has them.
    private func say(_ words: String) async {
        room.transcriber = { _ in words }
        let turn = Task { await room.reply(in: atlas, to: []) }
        await wait { !agent.prompts.isEmpty || atlas.lines.contains { $0.role == .you && $0.text == words } }
        agent.stop()
        await turn.value
    }

    @Test(.timeLimit(.minutes(1))) func sayingCloseItClosesItWithoutTheAgent() async {
        _ = room.open(box, from: "atlas")
        await say("Can you close that box?")
        #expect(atlas.box == nil && agent.prompts.isEmpty && atlas.state == .ready)
    }

    @Test(.timeLimit(.minutes(1))) func withNoBoxCloseItIsForTheAgent() async {
        await say("Close it")
        #expect(agent.prompts == ["Close it"])
    }

    @Test(.timeLimit(.minutes(1)), arguments: [("The second one", true), ("What about the second one?", false), ("Tell me more", false)])
    func sayingAChoiceClosesTheBox(_ words: String, _ closes: Bool) async {
        _ = room.open(box, from: "atlas")
        await say(words)
        #expect(agent.prompts == [words] && (atlas.box == nil) == closes)
    }

    @Test func turnedOffThereIsNoToolAndNoBox() {
        #expect(room.tools(for: atlas) == [.askAgent, .box])
        _ = room.open(box, from: "atlas")
        for edit in [{ $0.agentsShowThings = false }, { $0.island = false }] as [(inout LairConfig) -> Void] {
            room.apply(Self.config())
            _ = room.open(box, from: "atlas")
            room.apply(Self.config(edit))
            #expect(room.tools(for: atlas) == [.askAgent] && atlas.box == nil)
            #expect(room.open(box, from: "atlas").contains("turned the box off") && atlas.box == nil)
        }
        room.agentsAskEachOther = false
        #expect(room.tools(for: atlas).isEmpty)
        atlas.agent.kind = .hermes
        room.agentsShowThings = true
        #expect(room.tools(for: atlas).isEmpty)
    }

    @Test func aMissingPictureIsSaidToTheAgent() async {
        let link = CallLink()
        link.url = URL(string: "http://127.0.0.1:1/mcp")
        link.start(for: room)
        let access = link.access(for: "atlas", to: [.box])
        let token = access?.headers["Authorization"].map { String($0.dropFirst(7)) } ?? ""
        let answer = await link.open(.init(title: "", content: "", image: "/nowhere/a.png", choices: []), token: token)
        #expect(answer?.contains("no picture") == true && atlas.box == nil)
        #expect(await link.open(.init(title: "T", content: "C", image: "", choices: []), token: token)?.contains("open") == true)
        #expect(atlas.box == Box(title: "T", markdown: "C"))
        #expect(await link.open(.init(title: "T", content: "C", image: "", choices: []), token: "other") == nil)
    }

    /// The agent has the same id in its next call, so only the token tells them apart.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func aPictureReadTooLateIsDropped(_ hangsUp: Bool) async throws {
        let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        let file = FileManager.default.temporaryDirectory.appending(path: "late-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try NSBitmapImageRep(cgImage: #require(context?.makeImage())).representation(using: .png, properties: [:])?.write(to: file)
        let picture = try #require(Box.Picture(path: file.path))

        let link = CallLink()
        link.url = URL(string: "http://127.0.0.1:1/mcp")
        link.start(for: room)
        let (reading, started) = AsyncStream.makeStream(of: Void.self), (release, finish) = AsyncStream.makeStream(of: Void.self)
        link.readPicture = { _ in
            started.yield()
            for await _ in release { break }
            return picture
        }
        let token = try #require(link.access(for: "atlas", to: [.box])?.headers["Authorization"]).dropFirst(7)
        let opening = Task { await link.open(.init(title: "T", content: "", image: "/a.png", choices: []), token: String(token)) }
        for await _ in reading { break }
        if hangsUp {
            room.hangUp(atlas)
            _ = link.access(for: "atlas", to: [.box])
            room.connect(atlas, to: Agent())
        }
        finish.yield()
        #expect((await opening.value == nil) == hangsUp)
        #expect((atlas.box == nil) == hangsUp && atlas.lines.isEmpty == hangsUp)
    }

    @Test func onlyWebLinksOpen() {
        func links(_ text: String) -> [String] { BoxContent.inline(text).runs.compactMap { $0.link?.absoluteString } }
        #expect(links("[a](https://a.com) [b](file:///etc/hosts) [c](x-app://run) [d](HTTP://d.com)") == ["https://a.com", "HTTP://d.com"])
    }

    /// Long content stays inside the window the island is drawn in.
    @Test func theLargestBoxFits() {
        let model = IslandModel()
        let long = Box(title: String(repeating: "Long title ", count: 12), markdown: String(repeating: "Line of text\n\n", count: 80),
                       choices: Array(repeating: String(repeating: "a long choice ", count: 3), count: 6))
        _ = room.open(long, from: "atlas")
        let host = NSHostingView(rootView: IslandView(room: room, model: model))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Island.canvas), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<40 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        #expect(model.size.height > 400 && model.size.height <= Island.canvas.height)
        window.close()
    }
}
