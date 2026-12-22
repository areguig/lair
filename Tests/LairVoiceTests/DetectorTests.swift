import AVFoundation
import FluidAudio
import LairCore
@testable import LairVoice
import Testing

/// Real speech through the real voice detector. Skipped where the detector's model isn't downloaded, such as CI.
@Suite(.enabled(if: FileManager.default.fileExists(
    atPath: MLModelConfigurationUtils.defaultModelsDirectory(for: .vad).path)))
struct DetectorTests {
    /// A pause, the silence in the middle of a sentence, and whether the detector hears one answer or two.
    @Test(arguments: [
        (SendingPause.short, 0.4, 1), (.short, 1.4, 2),
        (.normal, 1.0, 1), (.normal, 2.2, 2),
        (.long, 1.9, 1), (.long, 3.3, 2),
    ])
    func aSilenceEndsYourAnswerOnlyOnceItLastsThePause(pause: SendingPause, silence: Double, answers: Int) async throws {
        let speech = try Self.speech.get()
        let audio = speech + Self.quiet(silence) + speech + Self.quiet(4)
        #expect(try await Self.ends(in: audio, pause: pause).count == answers)
    }

    @Test(arguments: SendingPause.allCases)
    func yourAnswerEndsSoonAfterThePause(pause: SendingPause) async throws {
        let speech = try Self.speech.get()
        let end = try #require(try await Self.ends(in: speech + Self.quiet(4), pause: pause).first)
        let waited = end - Double(speech.count) / 16_000
        // Speech fading out, the silence's start and its end each round up to a chunk of the detector.
        let rounding = 3 * Double(VoiceModels.detectorChunk) / 16_000
        #expect(waited >= pause.seconds && waited <= pause.seconds + rounding, "waited \(waited) s")
    }

    /// Loaded once: the model takes over a second.
    private static let voice = Task {
        let voice = VoiceModels()
        await voice.loadDetection()
        return voice
    }

    /// When the detector heard speech end, in seconds from the start.
    private static func ends(in audio: [Float], pause: SendingPause) async throws -> [Double] {
        let voice = await voice.value
        var detector = try #require(await voice.detector(pause: pause))
        var ends: [Double] = []
        for end in stride(from: VoiceModels.detectorChunk, through: audio.count, by: VoiceModels.detectorChunk) {
            let wasSpeaking = detector.speaking
            detector = try await voice.listen(detector, to: Array(audio[..<end]))
            if wasSpeaking, !detector.speaking { ends.append(Double(end) / 16_000) }
        }
        return ends
    }

    private static func quiet(_ seconds: Double) -> [Float] { Array(repeating: 0, count: Int(seconds * 16_000)) }

    /// Made once: `say` takes over a second.
    private static let speech = Result { try say("Rename the button") }

    /// `text` said by macOS, as 16 kHz mono samples without the silence around it.
    private static func say(_ text: String) throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = try Process.run(URL(fileURLWithPath: "/usr/bin/say"),
                                  arguments: ["-o", url.path, "--data-format=LEF32@16000", text])
        say.waitUntilExit()
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: try #require(buffer.floatChannelData)[0], count: Int(buffer.frameLength)))
        let loud = { (sample: Float) in abs(sample) > 0.01 }
        let first = try #require(samples.firstIndex(where: loud)), last = try #require(samples.lastIndex(where: loud))
        return Array(samples[first...last])
    }
}
