import FluidAudio
import Foundation
import os

/// A loaded speech model.
protocol Recognizer: Sendable {
    /// 16 kHz mono samples to text, favouring `names` over words that sound alike.
    func text(of samples: [Float], names: [String]) async throws -> String
}

extension AsrManager: Recognizer {
    func text(of samples: [Float], names: [String]) async throws -> String {
        setCustomVocabulary(names.map { CustomVocabularyTerm(text: $0) })
        var decoderState = TdtDecoderState.make(decoderLayers: decoderLayerCount)
        return try await transcribe(samples, decoderState: &decoderState).text
    }
}

/// Hears with Parakeet Ultra, and with Parakeet v3, which Lair used before, whenever Ultra is missing or doesn't work.
/// No model is used before it has transcribed something, so a broken one never takes the place of one that works.
actor SpeechRecognition {
    /// Where models come from, so tests can stand in for the real ones.
    struct Models: Sendable {
        let isOnDisk: @Sendable (AsrModelVersion) -> Bool
        /// Downloads the model first when it isn't on this Mac.
        let load: @Sendable (AsrModelVersion, _ progress: @escaping @Sendable (Double) -> Void) async throws -> any Recognizer

        static let parakeet = Models(
            isOnDisk: { AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: $0), version: $0) },
            load: { version, progress in
                let models = try await AsrModels.downloadAndLoad(version: version) { progress($0.fractionCompleted) }
                let asr = AsrManager()
                try await asr.loadModels(models)
                return asr
            })
    }

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "lair", category: "voice")

    private let models: Models
    private var recognizer: (any Recognizer)?
    private var upgrading = false

    init(models: Models = .parakeet) {
        self.models = models
    }

    func load(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let hasOlder = models.isOnDisk(.v3)
        // Right after an update, or offline since: `upgrade` gets Ultra while v3 does the hearing.
        if hasOlder, !models.isOnDisk(.ultra) {
            recognizer = try await working(.v3, progress: progress)
            return
        }
        do {
            recognizer = try await working(.ultra, progress: progress)
        } catch {
            guard hasOlder else { throw error }
            Self.log.error("Parakeet Ultra doesn't work, using v3: \(error.localizedDescription, privacy: .public)")
            recognizer = try await working(.v3, progress: progress)
        }
    }

    /// Downloads Ultra if it's missing, then swaps it in; something being transcribed at that moment finishes on v3.
    /// A failed download is tried again at the next launch, and picks up where it stopped.
    func upgrade() async {
        guard !upgrading, !models.isOnDisk(.ultra) else { return }
        upgrading = true
        defer { upgrading = false }
        do {
            recognizer = try await working(.ultra)
            Self.log.notice("speech recognition upgraded to Parakeet Ultra")
        } catch {
            Self.log.error("speech recognition stays on Parakeet v3: \(error.localizedDescription, privacy: .public)")
        }
    }

    func transcribe(_ samples: [Float], names: [String]) async throws -> String {
        guard let recognizer else { throw VoiceModels.Failure.notLoaded }
        return try await recognizer.text(of: samples, names: names)
    }

    /// The model, once it has transcribed a second of silence: files can be complete and still not run.
    private func working(_ version: AsrModelVersion,
                         progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> any Recognizer {
        let recognizer = try await models.load(version, progress)
        _ = try await recognizer.text(of: [Float](repeating: 0, count: 16_000), names: [])
        return recognizer
    }
}
