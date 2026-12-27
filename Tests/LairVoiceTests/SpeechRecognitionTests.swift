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

    /// Models that say which one they are; loading one puts it on disk, as a download does.
    private func recognition(onDisk: [AsrModelVersion], ultra: Ultra = .works) -> SpeechRecognition {
        let disk = Disk(onDisk)
        return SpeechRecognition(models: .init(isOnDisk: disk.has, load: { version, _ in
            disk.add(version)
            guard version == .ultra else { return Fake(name: "v3", runs: true) }
            if ultra == .doesNotLoad { throw Broken() }
            return Fake(name: "ultra", runs: ultra == .works)
        }))
    }

    private final class Disk: Sendable {
        private let versions: Mutex<[AsrModelVersion]>
        init(_ versions: [AsrModelVersion]) { self.versions = Mutex(versions) }
        func has(_ version: AsrModelVersion) -> Bool { versions.withLock { $0.contains { $0 == version } } }
        func add(_ version: AsrModelVersion) { versions.withLock { $0.append(version) } }
    }

    private func heard(by recognition: SpeechRecognition) async throws -> String {
        try await recognition.transcribe([], names: [])
    }

    @Test(arguments: [[], [.ultra], [.v3, .ultra]] as [[AsrModelVersion]]) func hearsWithUltra(onDisk: [AsrModelVersion]) async throws {
        let recognition = recognition(onDisk: onDisk)
        try await recognition.load()
        #expect(try await heard(by: recognition) == "ultra")
    }

    @Test func afterAnUpdateHearsWithV3UntilUltraIsThere() async throws {
        let recognition = recognition(onDisk: [.v3])
        try await recognition.load()
        #expect(try await heard(by: recognition) == "v3")
        await recognition.upgrade()
        #expect(try await heard(by: recognition) == "ultra")
    }

    @Test(arguments: [Ultra.doesNotLoad, .doesNotRun]) private func aBrokenUltraNeverReplacesV3(ultra: Ultra) async throws {
        let recognition = recognition(onDisk: [.v3], ultra: ultra)
        try await recognition.load()
        await recognition.upgrade()
        #expect(try await heard(by: recognition) == "v3")
        // The next launch, with Ultra's files now complete on disk.
        try await recognition.load()
        #expect(try await heard(by: recognition) == "v3")
    }

    @Test(arguments: [Ultra.doesNotLoad, .doesNotRun]) private func withoutV3ABrokenUltraIsAFailure(ultra: Ultra) async throws {
        let recognition = recognition(onDisk: [.ultra], ultra: ultra)
        await #expect(throws: Broken.self) { try await recognition.load() }
        await #expect(throws: VoiceModels.Failure.self) { try await heard(by: recognition) }
    }
}
