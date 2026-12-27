import FluidAudio
@testable import LairVoice
import Synchronization
import Testing

struct SpeechRecognitionTests {
    private struct Broken: Error {}

    private struct Fake: Recognizer {
        let name: String
        let runs: Bool

        func text(of samples: [Float], names: [String]) async throws -> String {
            guard runs else { throw Broken() }
            return name
        }
    }

    private enum Ultra { case works, doesNotLoad, doesNotRun }

    /// Models that say which one they are. A download puts one on disk, and makes it work when `repairs`.
    private final class Shelf: Sendable {
        private let state: Mutex<(onDisk: [AsrModelVersion], ultra: Ultra, downloads: Int)>
        private let repairs: Bool

        init(_ onDisk: [AsrModelVersion], ultra: Ultra = .works, repairs: Bool = false) {
            state = Mutex((onDisk, ultra, 0))
            self.repairs = repairs
        }

        var downloads: Int { state.withLock { $0.downloads } }

        var models: SpeechRecognition.Models {
            .init(isOnDisk: { version in self.state.withLock { $0.onDisk.contains { $0 == version } } },
                  open: { try self.model($0) },
                  download: { version, _ in
                      self.state.withLock {
                          $0.downloads += 1
                          $0.onDisk.append(version)
                          if self.repairs { $0.ultra = .works }
                      }
                      return try self.model(version)
                  })
        }

        private func model(_ version: AsrModelVersion) throws -> Fake {
            guard version == .ultra else { return Fake(name: "v3", runs: true) }
            let ultra = state.withLock { $0.ultra }
            if ultra == .doesNotLoad { throw Broken() }
            return Fake(name: "ultra", runs: ultra == .works)
        }
    }

    private func heard(by recognition: SpeechRecognition) async throws -> String {
        try await recognition.transcribe([], names: [])
    }

    @Test(arguments: [([], 1), ([.ultra], 0), ([.v3, .ultra], 0)] as [([AsrModelVersion], Int)])
    func hearsWithUltra(onDisk: [AsrModelVersion], downloads: Int) async throws {
        let shelf = Shelf(onDisk)
        let recognition = SpeechRecognition(models: shelf.models)
        try await recognition.load()
        await recognition.upgrade()
        #expect(try await heard(by: recognition) == "ultra")
        #expect(shelf.downloads == downloads)
    }

    @Test func afterAnUpdateHearsWithV3UntilUltraIsThere() async throws {
        let recognition = SpeechRecognition(models: Shelf([.v3]).models)
        try await recognition.load()
        #expect(try await heard(by: recognition) == "v3")
        await recognition.upgrade()
        #expect(try await heard(by: recognition) == "ultra")
    }

    @Test(arguments: [Ultra.doesNotLoad, .doesNotRun]) private func aBrokenUltraNeverReplacesV3(ultra: Ultra) async throws {
        let shelf = Shelf([.v3], ultra: ultra)
        let recognition = SpeechRecognition(models: shelf.models)
        try await recognition.load()
        await recognition.upgrade()
        #expect(try await heard(by: recognition) == "v3")
        // The next launch, with Ultra's files now complete on disk: v3 hears without waiting for a download.
        let next = SpeechRecognition(models: shelf.models)
        try await next.load()
        #expect(try await heard(by: next) == "v3")
        #expect(shelf.downloads == 1)
    }

    @Test func aDamagedUltraIsRepairedWhileV3Hears() async throws {
        let recognition = SpeechRecognition(models: Shelf([.v3, .ultra], ultra: .doesNotLoad, repairs: true).models)
        try await recognition.load()
        #expect(try await heard(by: recognition) == "v3")
        await recognition.upgrade()
        #expect(try await heard(by: recognition) == "ultra")
    }

    @Test(arguments: [Ultra.doesNotLoad, .doesNotRun]) private func withoutV3ABrokenUltraIsAFailure(ultra: Ultra) async throws {
        let recognition = SpeechRecognition(models: Shelf([.ultra], ultra: ultra).models)
        await #expect(throws: Broken.self) { try await recognition.load() }
        await #expect(throws: VoiceModels.Failure.self) { try await heard(by: recognition) }
    }
}
