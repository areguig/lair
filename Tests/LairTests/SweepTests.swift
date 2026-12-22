import Foundation
@testable import Lair
import LairCore
import LairMCP
import Testing

@MainActor struct SweepTests {
    /// The guest settings a config already has at launch, never changed since.
    private let room: Room = {
        var config = LairConfig(agents: [])
        config.guests = .standard
        return Room(config: config)
    }()

    private func visitor(_ id: String, heard minutes: Double) -> Call {
        let call = room.call(for: Guest(id: id, name: id))
        call.heard = .now - minutes * 60
        return call
    }

    @Test(.timeLimit(.minutes(1))) func guestsGoneQuietLeaveWithoutTheSettingsChanging() async {
        let quiet = visitor("quiet", heard: 31), recent = visitor("recent", heard: 29)
        let sweep = Task { await room.sweep(every: .milliseconds(5)) }
        defer { sweep.cancel() }
        while quiet.inCall, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(!quiet.inCall && recent.inCall)
    }

    @Test func aGuestWaitingForYourAnswerStays() {
        let asking = visitor("asking", heard: 31)
        asking.questionText = "Ship it?"
        room.dismissIdleGuests()
        #expect(asking.inCall)
    }
}
