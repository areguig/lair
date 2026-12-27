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
        /// Opens a model that is on this Mac, and never waits for the network.
        let open: @Sendable (AsrModelVersion) async throws -> any Recognizer
        /// Downloads what's missing, and downloads again a file that doesn't load.
        let download: @Sendable (AsrModelVersion, _ progress: @escaping @Sendable (Double) -> Void) async throws -> any Recognizer

        static let parakeet = Models(
            isOnDisk: { AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: $0), version: $0) },
            open: { version in
                try await recognizer(AsrModels.loadLocal(from: AsrModels.defaultCacheDirectory(for: version), version: version))
            },
            download: { version, progress in
                try await recognizer(AsrModels.downloadAndLoad(version: version) { progress($0.fractionCompleted) })
            })

        private static func recognizer(_ models: AsrModels) async throws -> AsrManager {
            let asr = AsrManager()
            try await asr.loadModels(models)
            return asr
        }
    }

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "lair", category: "voice")

    private let models: Models
    private var recognizer: (any Recognizer)?
    private var needsUpgrade = false

    init(models: Models = .parakeet) {
        self.models = models
    }

    /// A model on this Mac is enough to start with; only a Mac with none that works waits for a download.
    func load(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        for version in [AsrModelVersion.ultra, .v3] where models.isOnDisk(version) {
            do {
                recognizer = try await Self.tried(models.open(version))
                needsUpgrade = version != .ultra
                return
            } catch {
                Self.log.error("speech model \("\(version)", privacy: .public) doesn't work: \(error.localizedDescription, privacy: .public)")
            }
        }
        recognizer = try await Self.tried(models.download(.ultra, progress))
    }

    /// While v3 does the hearing, downloads or repairs Ultra, then swaps it in; something being transcribed at that
    /// moment finishes on v3. If it fails, the next launch tries again, and picks up where the download stopped.
    func upgrade() async {
        guard needsUpgrade else { return }
        needsUpgrade = false
        do {
            recognizer = try await Self.tried(models.download(.ultra) { _ in })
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
    private static func tried(_ recognizer: any Recognizer) async throws -> any Recognizer {
        _ = try await recognizer.text(of: [Float](repeating: 0, count: 16_000), names: [])
        return recognizer
    }
}
