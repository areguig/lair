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
        #expect(agent.prompts == [picked("Wait") + "Wait"] && agent.interruptions == 0)
        #expect(atlas.lines.last { $0.role == .you }?.text == "Wait")
        room.hangUp(atlas)
    }

    @Test(.timeLimit(.minutes(1))) func whatYouTypeIsYourAnswerLetterForLetter() async {
        _ = room.open(Box(title: "Two ways", choices: ["Wait"], input: "Name"), from: "atlas")
        room.type("close it", in: atlas)
        #expect(atlas.box == nil)
        await wait { !agent.prompts.isEmpty }
        #expect(agent.prompts == [VoicePrompt.boxClosed("Two ways", .typed) + "\n\nclose it"])
        #expect(atlas.lines.last { $0.role == .you }?.text == "close it")
        room.hangUp(atlas)
    }

    /// The panel has the keyboard only while you type in the field.
    @Test func theFieldTakesTheKeyboardOnlyWhenClicked() async throws {
        var sent: [String] = [], hasField = true
        let panel = IslandPanel(contentRect: NSRect(x: -4000, y: 0, width: BoxView.width, height: 200),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hasField = { hasField }
        panel.contentView = IslandHost(rootView: BoxView(
            box: Box(title: "T", markdown: "text", input: "Project name"), agent: "Atlas", tint: .blue,
            choose: { _ in }, type: { sent.append($0) }, close: {}).frame(width: BoxView.width))
        panel.orderFrontRegardless()
        defer { panel.close() }
        try await settle(panel)
        func find(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(find).first }
        let field = try #require(panel.contentView.flatMap(find))
        #expect(!panel.isKeyWindow)
        try await click(NSPoint(x: panel.frame.width / 2, y: panel.frame.height - 60), in: panel)
        #expect(!panel.isKeyWindow)

        // What a click on the field does. A sent one would follow the mouse in a loop of its own, which ends the test run.
        #expect(field.needsPanelToBecomeKey)
        panel.makeKey()
        panel.makeFirstResponder(field)
        #expect(panel.isKeyWindow)
        panel.returnKeyboard()
        #expect(panel.isKeyWindow)
        let editor = try #require(panel.firstResponder as? NSTextView)
        for (typed, expected) in [("  ", []), ("Łódź-kit ", ["  Łódź-kit "])] {
            editor.insertText(typed, replacementRange: NSRange(location: NSNotFound, length: 0))
            try await settle(panel)
            field.sendAction(field.action, to: field.target)
            try await settle(panel)
            #expect(sent == expected)
        }

        panel.makeFirstResponder(nil)
        panel.returnKeyboard()
        #expect(!panel.isKeyWindow && panel.isVisible)
        hasField = false
        #expect(!panel.canBecomeKey)
    }

    @Test(arguments: [([], nil, "Say only the gist"), (["a"], nil, "clicks one, or says it"), ([], "Name", "types it, or says it"),
                      (["a"], "Name", "clicks one, types, or says it")] as [([String], String?, String)])
    func theAgentLearnsHowYouCanAnswer(_ choices: [String], _ input: String?, _ expected: String) {
        #expect(room.open(Box(title: "T", choices: choices, input: input), from: "atlas").contains(expected))
    }

    @Test(.timeLimit(.minutes(1))) func aClickWhileItTalksCutsIn() async {
        atlas.turn = Task { await room.converse(in: atlas, prompt: "Compare them", speech: 0, start: Room.clock.now) }
        atlas.state = .thinking
        await wait { !agent.prompts.isEmpty }
        _ = room.open(box, from: "atlas")
        room.choose("Wait", in: atlas)
        await wait { agent.prompts.count == 2 }
        #expect(agent.prompts == ["Compare them", picked("Wait") + "Wait"] && agent.interruptions == 1)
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

    /// What the agent hears before your words once you clicked a choice.
    private func picked(_ choice: String) -> String { VoicePrompt.boxClosed(box.title, .clicked(choice)) + "\n\n" }

    /// Says `words` to the agent, and waits until Lair or the agent has them.
    private func say(_ words: String) async {
        room.transcriber = { _ in words }
        var handled = false
        let turn = Task { await room.reply(in: atlas, to: []); handled = true }
        await wait { handled || agent.prompts.last?.hasSuffix(words) == true }
        agent.stop()
        await turn.value
    }

    @Test(.timeLimit(.minutes(1))) func sayingCloseItClosesItAndTheAgentHearsOfItNext() async {
        _ = room.open(box, from: "atlas")
        await say("Can you close that box?")
        #expect(atlas.box == nil && agent.prompts.isEmpty && atlas.state == .ready)
        await say("What's next?")
        await say("And then?")
        #expect(agent.prompts == [VoicePrompt.boxClosed("Two ways", .closed) + "\n\nWhat's next?", "And then?"])
    }

    /// It closed it itself, or opened another: nothing to tell.
    @Test(.timeLimit(.minutes(1))) func whatTheAgentDoesWithTheBoxIsNotToldBack() async {
        _ = room.open(box, from: "atlas")
        _ = room.open(Box(title: "Code", markdown: "x"), from: "atlas")
        _ = room.closeBox(from: "atlas")
        room.dismissBox(of: atlas)
        await say("Hello")
        #expect(agent.prompts == ["Hello"])
    }

    @Test(.timeLimit(.minutes(1))) func withNoBoxCloseItIsForTheAgent() async {
        await say("Close it")
        #expect(agent.prompts == ["Close it"])
    }

    /// Lair doesn't work out whether you picked one: the agent does, and closes the box.
    @Test(.timeLimit(.minutes(1)), arguments: ["Wait", "The second one", "I can see two choices"])
    func whatYouSayGoesToTheAgentAndTheBoxStays(_ words: String) async {
        _ = room.open(box, from: "atlas")
        await say(words)
        #expect(agent.prompts == [words] && atlas.box == box)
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

    @Test func theAgentLearnsWhatYouHaveToScrollFor() {
        let table = "| Format | Read aloud |\n|---|---|\n| Markdown | no |\n| Text | yes |\n\n"
        let list = "## Nested\n- one\n  - two\n    - three\n- four\n\n"
        let long = Box(title: "All of it", markdown: table + list + "```diff\n" + String(repeating: "+ a line\n", count: 14) + "```\n> The quote")
        #expect(BoxView.firstHidden(in: long) == .code(Array(repeating: "+ a line", count: 14).joined(separator: "\n"), language: "diff"))
        #expect(room.open(long, from: "atlas").contains("scroll to see it from \"+ a line\" on"))
        #expect(BoxView.firstHidden(in: Box(markdown: table + list + "> The quote")) == nil)
        #expect(!room.open(box, from: "atlas").contains("scroll"))
    }

    /// What it tells the agent is what the island draws.
    @Test(arguments: [3, 6, 9, 10, 11, 12, 13, 20]) func whatItSaysIsHiddenIsWhatScrolls(_ lines: Int) async throws {
        let box = Box(title: "T", markdown: (1...lines).map { "Line \($0)" }.joined(separator: "\n\n"))
        let (window, scroll) = try await drawn(box)
        defer { window.close() }
        let overflows = try #require(scroll.documentView).frame.height > scroll.contentSize.height + 1
        #expect((BoxView.firstHidden(in: box) != nil) == overflows)
    }

    /// "More below" shows the rest, and goes away at the end.
    @Test func clickingMoreBelowScrolls() async throws {
        let box = Box(title: "T", markdown: (1...30).map { "Line \($0)" }.joined(separator: "\n\n"))
        let (window, scroll) = try await drawn(box)
        defer { window.close() }
        let bottom = scroll.convert(scroll.bounds, to: nil).minY
        func click() async throws { try await self.click(NSPoint(x: window.frame.width / 2, y: bottom + 10), in: window) }
        #expect(scroll.documentVisibleRect.minY == 0)
        try await click()
        let first = scroll.documentVisibleRect.minY
        #expect(first > 200)
        try await click()
        #expect(abs(scroll.documentVisibleRect.maxY - (scroll.documentView?.frame.height ?? 0)) < 1)
    }

    private func drawn(_ box: Box) async throws -> (NSWindow, NSScrollView) {
        let view = BoxView(box: box, agent: "Atlas", tint: .blue, choose: { _ in }, type: { _ in }, close: {}).frame(width: BoxView.width)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: BoxView.width, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        // A window that isn't on screen takes no clicks.
        window.orderFrontRegardless()
        try await settle(window)
        func find(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(find).first }
        return (window, try #require(window.contentView.flatMap(find)))
    }

    private func click(_ place: NSPoint, in window: NSWindow) async throws {
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return }
        window.sendEvent(down)
        window.sendEvent(up)
        try await settle(window)
    }

    /// Lets SwiftUI draw. It leaves the main thread to the other tests meanwhile: holding it makes them run out of time.
    private func settle(_ window: NSWindow) async throws {
        for _ in 0..<10 {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Long content stays inside the window the island is drawn in.
    @Test func theLargestBoxFits() async throws {
        let model = IslandModel()
        let long = Box(title: String(repeating: "Long title ", count: 12), markdown: String(repeating: "Line of text\n\n", count: 80),
                       choices: Array(repeating: String(repeating: "a long choice ", count: 3), count: 6),
                       input: "A hint")
        _ = room.open(long, from: "atlas")
        let host = NSHostingView(rootView: IslandView(room: room, model: model))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Island.canvas), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        try await settle(window)
        #expect(model.size.height > 400 && model.size.height <= Island.canvas.height)
        window.close()
    }
}
