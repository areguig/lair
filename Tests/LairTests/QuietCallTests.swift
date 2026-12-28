import Foundation
@testable import Lair
import LairCore
import LairMCP
import Testing

@MainActor struct QuietCallTests {
    private func room(hangingUpAfter minutes: Int?) -> Room {
        var config = LairConfig(agents: [AgentConfig(id: "one", name: "One", kind: .acp, voice: "anna", color: "#000000")])
        config.hangUpAfterMinutes = minutes
        return Room(config: config)
    }

    /// The room's only call, open and quiet for `minutes`.
    private func call(in room: Room, quietFor minutes: Double, session: FakeSession = FakeSession()) -> Call {
        let call = room.calls[0]
        call.session = session
        call.state = .ready
        call.quietSince = .now - minutes * 60
        return call
    }

    @Test func aQuietCallHangsUpAndSaysWhy() {
        let room = room(hangingUpAfter: 15), session = FakeSession()
        let call = call(in: room, quietFor: 16, session: session)
        room.hangUpQuietCalls()
        #expect(!call.inCall && session.stopped)
        #expect(call.lines.map(\.text) == ["Hung up after 15 min of quiet. The next call starts a new conversation."])
    }

    /// An agent that writes down what Lair sends it.
    private struct WritingAgent {
        let log = FileManager.default.temporaryDirectory.appending(path: "agent-\(UUID().uuidString).log")
        var command: [String] {
            ["/bin/sh", "-c", #"""
                while read -r line; do
                  echo "$line" >> "$0"
                  id=$(echo "$line" | sed 's/.*"id":\([0-9]*\).*/\1/')
                  options='"configOptions":[{"id":"m","name":"Model","category":"model","type":"select","currentValue":"a","options":[{"value":"a","name":"Haiku"},{"value":"b","name":"Opus"}]}]'
                  case "$line" in
                    *protocolVersion*) result='"protocolVersion":1,"agentCapabilities":{"sessionCapabilities":{"resume":{}}}' ;;
                    *) result="\"sessionId\":\"new\",$options" ;;
                  esac
                  echo "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{$result}}"
                done
                """#, log.path]
        }

        /// The first message whose method ends with `method`, once it's there.
        func message(_ method: String) async throws -> [String: Any] {
            while true {
                for line in ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n") {
                    let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
                    if (message?["method"] as? String)?.hasSuffix(method) == true { return message?["params"] as? [String: Any] ?? [:] }
                }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
    }

    private func change(_ call: Call, in room: Room, _ edit: (inout AgentConfig) -> Void) {
        var config = LairConfig(agents: [call.agent])
        config.hangUpAfterMinutes = 15
        edit(&config.agents[0])
        room.apply(config)
    }

    /// A call on conversation "s1", where you switched to Opus and said "Hi".
    private func roomInACall(with agent: WritingAgent = .init()) async throws -> (Room, Call) {
        let room = room(hangingUpAfter: 15), call = room.calls[0]
        change(call, in: room) { $0.command = agent.command }
        room.connect(call, to: FakeSession(resumableID: "s1"))
        while call.conversation == nil { try await Task.sleep(for: .milliseconds(1)) }
        call.models = ["Haiku", "Opus"]
        await room.run(.model("opus"), in: call)
        call.lines.append(.init(role: .you, text: "Hi"))
        return (room, call)
    }

    private func beQuiet(_ call: Call, in room: Room) {
        call.quietSince = .now - 16 * 60
        room.hangUpQuietCalls()
    }

    @Test(.timeLimit(.minutes(1))) func talkingAgainGoesOnWithTheConversationAndItsModel() async throws {
        let agent = WritingAgent(), (room, call) = try await roomInACall(with: agent)
        defer { room.hangUp(call); try? FileManager.default.removeItem(at: agent.log) }
        #expect(call.model == "Opus")
        beQuiet(call, in: room)
        #expect(call.lines.last?.text.contains("where you left off") == true)
        try room.start(call)
        #expect(call.lines.contains { $0.text == "Hi" } && call.lines.last?.text == "Going on where you left off")
        #expect(try await agent.message("resume")["sessionId"] as? String == "s1")
        #expect(try await agent.message("set_config_option")["value"] as? String == "b")
    }

    @Test(.timeLimit(.minutes(1))) func hangingUpYourselfEndsTheConversation() async throws {
        let agent = WritingAgent(), (room, call) = try await roomInACall(with: agent)
        defer { room.hangUp(call); try? FileManager.default.removeItem(at: agent.log) }
        room.hangUp(call)
        try room.start(call)
        #expect(call.model == nil && call.lines.isEmpty)
        _ = try await agent.message("new")
    }

    /// Another folder doesn't have the conversation, whenever you change it.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func anotherFolderStartsANewConversation(_ duringTheCall: Bool) async throws {
        let agent = WritingAgent(), (room, call) = try await roomInACall(with: agent)
        defer { room.hangUp(call); try? FileManager.default.removeItem(at: agent.log) }
        if duringTheCall { change(call, in: room) { $0.directory = "/tmp" } }
        beQuiet(call, in: room)
        #expect(call.lines.last?.text.contains("new conversation") == duringTheCall)
        if !duringTheCall { change(call, in: room) { $0.directory = "/tmp" } }
        try room.start(call)
        #expect(call.lines.isEmpty)
        _ = try await agent.message("new")
    }

    @Test(.timeLimit(.minutes(1))) func anotherModelInSettingsReplacesTheOneYouSwitchedTo() async throws {
        let (room, call) = try await roomInACall()
        beQuiet(call, in: room)
        change(call, in: room) { $0.model = "Haiku" }
        #expect(call.model == nil && call.paused?.id == "s1")
    }

    @Test func aCallQuietForLessStaysOpen() {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 14)
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test(arguments: [nil, 0, -5]) func noQuietSpellMeansNever(minutes: Int?) {
        let room = room(hangingUpAfter: minutes)
        let call = call(in: room, quietFor: 10_000)
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func aNewQuietSpellAppliesToTheCallsAlreadyOpen() {
        let room = room(hangingUpAfter: nil)
        let call = call(in: room, quietFor: 16)
        var config = LairConfig(agents: [call.agent])
        config.hangUpAfterMinutes = 15
        room.apply(config)
        room.hangUpQuietCalls()
        #expect(!call.inCall)
    }

    @Test(arguments: [CallState.thinking, .speaking, .listening, .waiting])
    func aCallInTheMiddleOfSomethingStaysOpen(state: CallState) {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16)
        call.state = state
        room.hangUpQuietCalls()
        #expect(call.state == state)
    }

    @Test func anAgentWorkingInTheBackgroundStays() {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16, session: FakeSession(workingInBackground: true))
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func anAnswerYouHaventHeardKeepsTheCallOpen() {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16)
        call.unread = true
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func openingAnAnswerYouHadntHeardStartsTheQuietAgain() {
        let room = room(hangingUpAfter: 15)
        room.setSilent(true)
        let call = call(in: room, quietFor: 16)
        call.unread = true
        room.focus(call)
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func theQuietStartsAgainAfterEachTurn() {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16)
        call.state = .thinking
        call.state = .ready
        room.hangUpQuietCalls()
        #expect(call.inCall)
    }

    @Test func guestsKeepTheirOwnIdleTime() {
        let room = room(hangingUpAfter: 15)
        let guest = room.call(for: Guest(id: "g", name: "guest"))
        guest.quietSince = .now - 16 * 60
        room.hangUpQuietCalls()
        #expect(guest.inCall)
    }

    @Test(.timeLimit(.minutes(1))) func theSweepHangsUpQuietCalls() async {
        let room = room(hangingUpAfter: 15)
        let call = call(in: room, quietFor: 16)
        let sweep = Task { await room.sweep(every: .milliseconds(5)) }
        defer { sweep.cancel() }
        while call.inCall, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(!call.inCall)
    }
}
