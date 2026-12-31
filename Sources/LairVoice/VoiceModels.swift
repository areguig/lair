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

    private let recognition = SpeechRecognition()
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

        /// Hears speech end after `pause`.
        public init(pause: SendingPause) {
            segmentation = VadSegmentationConfig(minSilenceDuration: pause.seconds)
        }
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
        try await recognition.load { progress?(.recognition($0)) }
        progress?(.voices)
        // The first start downloads the voice model; the first synthesis warms it up, so pay for both now.
        _ = try await speech(for: "Ready.", voice: warmUpVoice, language: .english)
        await loadDetection()
        Task { await recognition.upgrade() }
    }

    /// Only listening for answers needs it; without it you press the key as before.
    func loadDetection() async {
        vad = try? await VadManager()
    }

    /// A fresh detector that hears speech end after `pause`, or nil when the model couldn't load.
    public func detector(pause: SendingPause) -> Detector? {
        vad == nil ? nil : Detector(pause: pause)
    }

    /// Feeds the detector every whole chunk of `samples` it hasn't heard yet.
    public func listen(_ detector: Detector, to samples: [Float]) async throws -> Detector {
        var detector = detector
        while samples.count - detector.heard >= Self.detectorChunk {
            guard let vad else { throw Failure.notLoaded }
            let chunk = Array(samples[detector.heard..<detector.heard + Self.detectorChunk])
            detector.state = try await vad.processStreamingChunk(chunk, state: detector.state, config: detector.segmentation).state
            detector.heard += Self.detectorChunk
        }
        return detector
    }

    /// 16 kHz mono samples to text. `names` are the agents', which the model favours over words that sound alike.
    public func transcribe(_ samples: [Float], names: [String] = []) async throws -> String {
        try await recognition.transcribe(samples, names: names)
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
        return try await client.speech(for: Speakable.numbers(text, in: language), voice: Voices.resolve(voice, language: language), at: url)
    }

    /// Stops the voice engines; called as the app quits.
    public nonisolated func stopSpeech() {
        pockets.values.forEach { $0.stop() }
    }
}
