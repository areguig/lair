import FluidAudio
import Foundation
import LairCore
import os

/// Speech-to-text, voice detection and the text-to-speech engines, loaded once and shared by every call.
public actor VoiceModels {
    public enum Failure: Error {
        case notLoaded
    }

    /// Where loading is: speech recognition downloads with a fraction (0...1), then the English voice engine, which reports none.
    public enum Progress: Equatable, Sendable {
        case recognition(Double)
        case voices
    }

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "lair", category: "voice")

    private var asr: AsrManager?
    private var upgrade: Task<Void, Never>?
    private var vad: VadManager?
    /// One engine per language, only created here: each starts when something first speaks in its language.
    private nonisolated let pockets = Dictionary(uniqueKeysWithValues: LairCore.Language.allCases.map {
        ($0, PocketServer(model: VoiceModels.model(for: $0), defaultVoice: Voices.defaultName(for: $0)))
    })
    private nonisolated let client = PocketClient()

    /// Where the voice detector is in what it has heard so far.
    public struct Detector: Sendable {
        fileprivate var state = VadStreamState.initial()
        fileprivate let segmentation: VadSegmentationConfig
        /// 16 kHz samples already heard.
        public fileprivate(set) var heard = 0
        public var speaking: Bool { state.triggered }
    }

    /// The detector reads 16 kHz audio in chunks of this many samples (256 ms).
    public static let detectorChunk = VadManager.chunkSize

    public init() {}

    /// The folders holding the models Lair loads, and no others: FluidAudio's cache is shared with other tools.
    /// Parakeet and Silero VAD sit in FluidAudio's folder in Application Support, the voices in Lair's own.
    /// Parakeet v3 and v2, which Lair used before Ultra, are listed too so Uninstall can reclaim their space; nothing
    /// else deletes them.
    public static var folders: [URL] {
        [
            AsrModels.defaultCacheDirectory(for: .ultra),
            AsrModels.defaultCacheDirectory(for: .v3),
            AsrModels.defaultCacheDirectory(for: .v2),
            MLModelConfigurationUtils.defaultModelsDirectory(for: .vad),
            PocketServer.home,
        ]
    }

    /// `progress` may be called from any queue.
    public func load(warmUpVoice: String, progress: (@Sendable (Progress) -> Void)? = nil) async throws {
        progress?(.recognition(0))
        let version = Self.startingModel { AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: $0), version: $0) }
        asr = try await Self.recognizer(version) { progress?(.recognition($0)) }
        progress?(.voices)
        // The first start downloads the voice model; the first synthesis warms it up, so pay for both now.
        _ = try await speech(for: "Ready.", voice: warmUpVoice, language: .english)
        await loadDetection()
        if version != .ultra { upgradeRecognition() }
    }

    /// Ultra, unless only the model it replaced is on this Mac: right after an update, or offline since.
    static func startingModel(isOnDisk: (AsrModelVersion) -> Bool) -> AsrModelVersion {
        !isOnDisk(.ultra) && isOnDisk(.v3) ? .v3 : .ultra
    }

    private static func recognizer(_ version: AsrModelVersion,
                                   progress: (@Sendable (Double) -> Void)? = nil) async throws -> AsrManager {
        let models = try await AsrModels.downloadAndLoad(version: version) { progress?($0.fractionCompleted) }
        let asr = AsrManager()
        try await asr.loadModels(models)
        return asr
    }

    /// Downloads Ultra while the older model does the hearing, then swaps it in. A failed download is tried again at the
    /// next launch, and picks up where it stopped.
    private func upgradeRecognition() {
        guard upgrade == nil else { return }
        upgrade = Task {
            do {
                let ultra = try await Self.recognizer(.ultra)
                // Heard once before it takes over: a model that loads but can't run never replaces one that works.
                _ = try await Self.transcribe([Float](repeating: 0, count: 16_000), with: ultra)
                // Something being transcribed now finishes on the older model.
                asr = ultra
                Self.log.notice("speech recognition upgraded to Parakeet Ultra")
            } catch {
                Self.log.error("speech recognition stays on Parakeet v3: \(error.localizedDescription, privacy: .public)")
            }
            upgrade = nil
        }
    }

    /// Only listening for answers needs it; without it you press the key as before.
    func loadDetection() async {
        vad = try? await VadManager()
    }

    /// A fresh detector that hears speech end after `pause`, or nil when the model couldn't load.
    public func detector(pause: SendingPause) -> Detector? {
        vad == nil ? nil : Detector(segmentation: VadSegmentationConfig(minSilenceDuration: pause.seconds))
    }

    /// Feeds the detector every whole chunk of `samples` it hasn't heard yet.
    public func listen(_ detector: Detector, to samples: [Float]) async throws -> Detector {
        guard let vad else { throw Failure.notLoaded }
        var detector = detector
        while samples.count - detector.heard >= Self.detectorChunk {
            let chunk = Array(samples[detector.heard..<detector.heard + Self.detectorChunk])
            detector.state = try await vad.processStreamingChunk(chunk, state: detector.state, config: detector.segmentation).state
            detector.heard += Self.detectorChunk
        }
        return detector
    }

    /// 16 kHz mono samples to text. `names` are the agents', which the model favours over words that sound alike.
    public func transcribe(_ samples: [Float], names: [String] = []) async throws -> String {
        guard let asr else { throw Failure.notLoaded }
        await asr.setCustomVocabulary(names.map { CustomVocabularyTerm(text: $0) })
        return try await Self.transcribe(samples, with: asr)
    }

    private static func transcribe(_ samples: [Float], with asr: AsrManager) async throws -> String {
        var decoderState = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        return try await asr.transcribe(samples, decoderState: &decoderState).text
    }

    /// The Pocket TTS model that speaks `language`.
    static func model(for language: LairCore.Language) -> String {
        switch language {
        case .english: "english_18m_2026-10"
        case .french: "french"
        }
    }

    /// Text to 24 kHz mono samples. A voice the language doesn't have (an older config's) is said in its default.
    public func speech(for text: String, voice: String, language: LairCore.Language) async throws -> [Float] {
        let url = try await pockets[language]!.ensureRunning()
        return try await client.speech(for: text, voice: Voices.resolve(voice, language: language), at: url)
    }

    /// Stops the voice engines; called as the app quits.
    public nonisolated func stopSpeech() {
        pockets.values.forEach { $0.stop() }
    }
}
