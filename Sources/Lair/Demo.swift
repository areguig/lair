import AVFoundation
import LairCore
import LairVoice
import SwiftUI

/// `Lair --demo <folder> [clip]` renders the demo video, or one of the site's short clips, from a script: a team of demo
/// agents on a Mac, the real Lair views and the real on-device voices. It writes <clip>.mov (picture), <clip>.wav (sound)
/// and loop.txt (the moments the README's short loop keeps, for ffmpeg); scripts/demo.sh turns them into the site's videos
/// and that loop.
@MainActor enum Demo {
    static let fps = 30
    static let canvas = CGSize(width: 1440, height: 900)
    static let scale: CGFloat = 4.0 / 3
    /// Your voice, a man's among women's: nobody should wonder who is talking.
    static let you = "bill_boerst", youInFrench = "charles"
    static let atlas = 0, iris = 1, sage = 2
    private(set) static var agents = team
    private static let team = [
        agent("Atlas", "Code", preset: .claude, voice: Voices.defaultName(), color: "#E08A4F"),
        agent("Iris", "Security", preset: .codex, voice: "jane", color: "#A66BF0"),
        agent("Sage", "Tests", preset: .claude, voice: "vera", color: "#3FB68B"),
    ]

    private static func agent(_ name: String, _ role: String, preset: AgentPreset, voice: String, color: String) -> AgentConfig {
        var agent = AgentConfig(id: name.lowercased(), name: name, preset: preset, voice: voice, color: color, directory: "~/dev/trips")
        agent.role = role
        return agent
    }

    /// The videos: the whole story, and one thing at a time.
    enum Clip: String, CaseIterable {
        case story = "demo", keyboard = "where-were-we", french, handsFree = "hands-free"
    }

    /// The clip named after a command's own arguments, else the story.
    static func clip(_ name: String?) throws -> Clip {
        guard let name else { return .story }
        guard let clip = Clip(rawValue: name) else { throw FrameError.notAClip(name) }
        return clip
    }

    private static func script(_ clip: Clip, voice: VoiceModels) async throws -> Script {
        if clip == .french {
            // In Sage's place.
            agents[sage] = agent("Margot", "Traduction", preset: .claude, voice: "estelle", color: "#3FB68B")
            agents[sage].language = .french
        }
        let script = Script(voice: voice)
        script.at { room in
            room.calls[atlas].details = "Sonnet 5.6"
            room.calls[iris].details = "gpt-6-luna"
            room.calls[sage].details = "Haiku 5.5"
            for call in room.calls { call.state = .ready }
            room.focusedID = room.calls[atlas].id
        }
        script.show(.panel)
        // The notch and the panel, as large as they fit together.
        script.camera(to: CGPoint(x: 926, y: 0), zoom: 1.4, over: 0)
        switch clip {
        case .story: try await story(script)
        case .keyboard: try await keyboard(script)
        case .french: try await french(script)
        case .handsFree: try await handsFree(script)
        }
        return script
    }

    // Where things are on the desktop, in points.
    static let notch = CGSize(width: 200, height: 32)
    static let menuIcon = CGPoint(x: canvas.width - 196, y: 16)
    /// The panel is 480 × 580 pt: under the menu icon, kept inside the screen.
    static let panelOrigin = CGPoint(x: min(menuIcon.x - 240, canvas.width - 480 - 8), y: 38)

    static func run(_ clip: Clip, into folder: URL) async throws {
        let voice = VoiceModels()
        defer { voice.stopSpeech() }
        try await voice.load(warmUpVoice: you)
        let script = try await script(clip, voice: voice)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await writeVideo(script, to: folder.appending(path: clip.rawValue + ".mov"))
        try writeSound(script, to: folder.appending(path: clip.rawValue + ".wav"))
        if clip == .story { try script.loop.write(to: folder.appending(path: "loop.txt"), atomically: true, encoding: .utf8) }
        print(script.outline)
    }

    /// The video: who is who, then one piece of work done by talking. Everything in it is what the app does.
    private static func story(_ s: Script) async throws {
        // What it's like without Lair, then with it: Lair itself stays off screen until you've said what it's for.
        s.ambience(try Film.sound(of: .before), volume: 0.5, for: 6.6)
        try await s.card(.film(.before, from: 0.4)) {
            s.wait(0.9)
            try await s.voice("I work with three coding agents.")
            s.wait(0.35)
            try await s.voice("All day, I read, and I type.")
            s.wait(0.7)
        }
        try await s.card(.film(.after, from: 3.6)) {
            s.wait(0.5)
            try await s.voice("Now, I just talk to them.")
            s.wait(0.6)
        }
        try await s.card(.team) {
            s.wait(0.7)
            for (agent, line) in ["Atlas writes the code.", "Iris checks security.", "Sage runs the tests."].enumerated() {
                s.introduce(agent)
                try await s.voice(line)
                s.wait(0.12)
            }
            s.wait(0.6)
        }

        try await s.keepInLoop {
            s.title("Ask one. It asks the others.")
            try await s.you("Atlas, is photo sharing ready? Check with Iris too.", to: atlas, key: true)
            s.wait(0.7)
            let question = "Is photo sharing safe to release? Anyone with a link can open the album."
            s.at { room in
                room.calls[atlas].lines.append(.init(role: .info, text: Phrase.asked(agent: "Iris", question: question).text(in: .english)))
                room.calls[iris].lines.append(.init(role: .info, text: Phrase.askedBy(agent: "Atlas", question: question).text(in: .english)))
                room.calls[iris].state = .thinking
            }
            try await s.lair(atlas, .askingAgent("Iris"), then: .thinking)
            s.wait(0.6)
            let found = "Not yet. The shared links never expire."
            s.at { room in
                room.calls[atlas].lines.append(.init(role: .info, text: Phrase.answered(agent: "Iris", answer: found).text(in: .english)))
                room.calls[iris].lines.append(.init(role: .agent, text: found))
                room.calls[iris].state = .ready
            }
            try await s.agent(atlas, says: "Almost. Iris says the shared links never expire. Shall I fix that?", after: 0.6)
        }
        try await s.you("Yes, do it.", to: atlas)
        s.wait(0.5)

        s.title("Nothing happens without your OK.")
        let request = ApprovalRequest(id: "edit", tool: "Edit", summary: "ShareLink.swift", spoken: "edit a file", canAlwaysAllow: true)
        s.earcon(.needsYou)
        s.at { $0.calls[atlas].pendingApproval = request }
        try await s.lair(atlas, .needsOK(action: request.spoken), then: .waiting)
        try await s.approveAll("Yes to all.", request, by: atlas)
        try await s.agent(atlas, says: "Done. Links now last seven days.", after: 0.8)

        s.title("Say a name to switch.")
        try await s.you("Sage, do the tests pass?", to: sage, from: atlas, sent: "do the tests pass?")
        try await s.agent(sage, says: "All 412 pass.", after: 0.6)
        try await s.you("Iris, is it safe now?", to: iris, from: sage, sent: "is it safe now?")
        try await s.agent(iris, says: "Yes. It's safe to release.", after: 0.6)
        try await s.you("Atlas, ship it.", to: atlas, from: iris, sent: "ship it.")
        try await s.agent(atlas, says: "On its way.", after: 0.6)
        s.wait(0.5)

        await s.card(.end) { s.wait(3.5) }
    }

    /// Back from the agent's own CLI: the call knows what happened there.
    private static func keyboard(_ s: Script) async throws {
        s.at { room in
            room.calls[atlas].state = .offline
            room.calls[atlas].atKeyboard = "demo"
        }
        s.title("Back from the keyboard? Just ask.")
        s.wait(0.9)
        s.at { room in
            let call = room.calls[atlas]
            call.atKeyboard = nil
            call.state = .ready
            call.lines = [.init(role: .info, text: "Back from the keyboard")]
        }
        s.wait(0.7)
        try await s.you("Where were we?", to: atlas, key: true)
        try await s.agent(atlas, says: "You just added the time zone test at the keyboard. All 413 tests pass.", after: 0.7)
        s.wait(0.8)
    }

    private static func french(_ s: Script) async throws {
        s.at { $0.focusedID = $0.calls[sage].id }
        s.title("Agents speak French, too.")
        try await s.you("Margot, où en est la traduction ?", to: sage, key: true)
        try await s.agent(sage, says: "Il reste deux écrans. Je les termine ?", after: 0.7)
        try await s.you("Oui, vas-y.", to: sage)
        try await s.agent(sage, says: "C'est parti.", after: 0.6)
        s.wait(0.8)
    }

    private static func handsFree(_ s: Script) async throws {
        s.title("Hold a key once. Then just talk.")
        try await s.you("Atlas, is the login page done?", to: atlas, key: true)
        try await s.agent(atlas, says: "Yes, since this morning.", after: 0.6)
        try await s.you("Iris, is it safe?", to: iris, from: atlas, sent: "is it safe?")
        try await s.agent(iris, says: "It is. I checked it twice.", after: 0.6)
        try await s.you("Sage, what's left to test?", to: sage, from: iris, sent: "what's left to test?")
        try await s.agent(sage, says: "Only the payment page.", after: 0.6)
        s.wait(0.8)
    }

    // MARK: - Rendering

    private static func writeVideo(_ script: Script, to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let width = Int(canvas.width * scale), height = Int(canvas.height * scale)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let frames = Int(script.time * Double(fps))
        for frame in 0..<frames {
            let time = Double(frame) / Double(fps)
            guard let image = render(script, at: time), let pool = adaptor.pixelBufferPool,
                  let buffer = pixelBuffer(from: image, pool: pool)
            else { throw FrameError.notDrawn(time) }
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
            if frame % (fps * 5) == 0 { print("frame \(frame)/\(frames)") }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    enum FrameError: LocalizedError, Equatable {
        case notTimes(String)
        case pastTheEnd([Double], length: Double)
        case notDrawn(Double)
        case notAClip(String)

        var errorDescription: String? {
            switch self {
            case .notTimes(let text): "“\(text)” isn't a list of seconds, such as 3,12.5"
            case .pastTheEnd(let times, let length): "\(times.map { "\($0)" }.joined(separator: ", ")) s is past the end, at \(length) s"
            case .notAClip(let name): "“\(name)” isn't one of \(Clip.allCases.map(\.rawValue).joined(separator: ", "))"
            case .notDrawn(let time): "couldn't draw the frame at \(time) s"
            }
        }
    }

    /// The seconds in "3,12.5"; one bad entry refuses them all, before the slow part starts.
    static func frameTimes(_ text: String) throws -> [Double] {
        try text.split(separator: ",", omittingEmptySubsequences: false).map {
            guard let time = Double($0.trimmingCharacters(in: .whitespaces)), time.isFinite, time >= 0
            else { throw FrameError.notTimes(text) }
            return time
        }
    }

    /// "003.0.png": in order in a folder, and the whole time, so 3.01 and 3.04 don't share a file.
    static func frameName(_ time: Double) -> String {
        let digits = "\(time)"
        return String(repeating: "0", count: max(0, 3 - digits.prefix { $0 != "." }.count)) + digits + ".png"
    }

    static func check(_ times: [Double], length: Double) throws {
        let late = times.filter { $0 > length }
        if !late.isEmpty { throw FrameError.pastTheEnd(late, length: length) }
    }

    /// `Lair --demo-frame <seconds>[,<seconds>…] <folder> [clip]`: stills, to check scenes without rendering the video.
    static func writeFrames(of clip: Clip, at times: [Double], into folder: URL) async throws {
        let voice = VoiceModels()
        defer { voice.stopSpeech() }
        try await voice.load(warmUpVoice: you)
        let script = try await script(clip, voice: voice)
        print(script.outline)
        try check(times, length: script.time)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for time in times {
            guard let image = render(script, at: time),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw FrameError.notDrawn(time) }
            try png.write(to: folder.appending(path: frameName(time)))
        }
    }

    private static func render(_ script: Script, at time: Double) -> CGImage? {
        let room = script.room(at: time), stage = script.stage(at: time)
        let renderer = ImageRenderer(content: DemoFrame(room: room, stage: stage,
                                                        time: time,
                                                        island: script.islandChange(at: time),
                                                        cards: script.cards(at: time), talkers: script.talkers(at: time)))
        renderer.scale = scale
        return renderer.cgImage
    }

    private static func pixelBuffer(from image: CGImage, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    private static func writeSound(_ script: Script, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        var samples = script.audio
        samples += Array(repeating: 0, count: max(0, Int(script.time * Script.sampleRate) - samples.count))
        let format = AVAudioFormat(standardFormatWithSampleRate: Script.sampleRate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    }
}

/// What's on screen at one moment, besides the room: the camera, the panel, the keys held.
struct Stage {
    enum Window { case panel }

    /// Starts on the whole canvas.
    var camera = (focus: CGPoint(x: 720, y: 450), zoom: 1.0)
    /// Seconds each window has been open.
    var open: [Window: Double] = [:]
    var keys: String?
}

/// Builds the demo's timeline: room changes, screen changes, cards and sounds placed on one track.
@MainActor final class Script {
    static let sampleRate = 24_000.0

    private(set) var time = 0.0
    private(set) var audio: [Float] = []
    private var steps: [(at: Double, apply: (Room) -> Void)] = []
    /// Agent lines that appear word by word while they are spoken.
    private var reveals: [(call: Int, start: Double, end: Double, text: String)] = []
    private var shots: [(start: Double, end: Double, focus: CGPoint, zoom: Double)] = []
    private var windows: [(at: Double, window: Stage.Window, open: Bool)] = []
    private var keyPresses: [(start: Double, end: Double, keys: String)] = []
    private var kept: [(start: Double, end: Double)] = []
    /// Full-screen scenes, and who talks when (nil is you).
    private var cards: [(start: Double, end: Double, card: DemoCard)] = []
    private var lines: [(start: Double, end: Double, by: Int?)] = []
    private var introductions: [(at: Double, call: Int)] = []
    /// When the island takes another shape, worked out once the story is told.
    private lazy var islandChanges = findIslandChanges()
    private let voice: VoiceModels

    init(voice: VoiceModels) {
        self.voice = voice
    }

    func wait(_ seconds: Double) { time += seconds }
    func at(_ apply: @escaping (Room) -> Void) { steps.append((time, apply)) }
    func camera(to focus: CGPoint, zoom: Double, over seconds: Double) { shots.append((time, time + seconds, focus, zoom)) }
    func show(_ window: Stage.Window) { windows.append((time, window, true)) }

    /// Covers the screen with `card` while `scene` plays.
    private func card(_ card: DemoCard, _ scene: () -> Void) {
        let start = time
        scene()
        cards.append((start, time, card))
    }

    func card(_ card: DemoCard, _ scene: () async throws -> Void) async rethrows {
        let start = time
        try await scene()
        cards.append((start, time, card))
    }

    /// A few big words between two scenes, while nobody talks.
    func title(_ text: String) {
        card(.title(text)) { wait(1.45) }
        wait(0.4)
    }

    /// Something you say on a card, outside any call.
    func voice(_ text: String) async throws {
        let samples = try await voice.speech(for: text, voice: Demo.you, language: .english)
        lines.append((time, time + Double(samples.count) / Self.sampleRate, nil))
        time += place(samples, at: time)
    }

    /// A sound under the voices from now on, fading at the end.
    func ambience(_ samples: [Float], volume: Float, for seconds: Double) {
        let count = min(samples.count, Int(seconds * Self.sampleRate)), fade = Self.sampleRate
        place(samples.prefix(count).enumerated().map { $1 * volume * Float(min(1, Double(count - $0) / fade)) }, at: time)
    }

    /// An agent appears on the card, as you name it.
    func introduce(_ call: Int) { introductions.append((time, call)) }

    /// The cards on screen, the newest last: one fades in over the one before it, or out to the desktop.
    func cards(at time: Double) -> [ShownCard] {
        cards.compactMap { card in
            guard card.start <= time, time < card.end + DemoCard.fade else { return nil }
            let followed = cards.contains { $0.start == card.end }
            let leaving = followed ? 0 : max(0, time - card.end) / DemoCard.fade
            let entering = card.start == 0 ? 1 : min(1, (time - card.start) / DemoCard.fade)
            return ShownCard(card: card.card, elapsed: time - card.start, opacity: min(entering, 1 - leaving))
        }
    }

    /// Who talks, or did last. Nil is you.
    func talkers(at time: Double) -> Talkers {
        var talkers = Talkers()
        for introduction in introductions where introduction.at <= time { talkers.introduced[introduction.call] = time - introduction.at }
        guard let index = lines.lastIndex(where: { $0.start <= time }) else { return talkers }
        let last = lines[index]
        talkers.sinceTalking = max(0, time - last.end)
        talkers.last = last.by
        talkers.talking = time < last.end
        talkers.sinceCard = !cards.contains { last.start < $0.end && $0.end <= time }
        return talkers
    }

    /// What happens in `scene` is also in the README's loop.
    func keepInLoop(_ scene: () async throws -> Void) async rethrows {
        let start = time
        try await scene()
        kept.append((start, time))
    }

    /// The loop's moments, as ffmpeg's `select` reads them.
    var loop: String { kept.map { String(format: "between(t,%.2f,%.2f)", $0.start, $0.end) }.joined(separator: "+") }

    /// A key chord shown on screen from now on, while the script carries on.
    func keys(_ keys: String, for seconds: Double) { keyPresses.append((time, time + seconds, keys)) }

    func earcon(_ earcon: Earcon) {
        place(Earcons.samples(for: earcon, sampleRate: Self.sampleRate).map { $0 * 0.6 }, at: time)
    }

    /// Your voice, heard by `call`: with the key held, or on its own right after the agent spoke.
    private func talk(_ text: String, to call: Int, key: Bool, language: Language) async throws {
        let samples = try await voice.speech(for: text, voice: language == .french ? Demo.youInFrench : Demo.you, language: language)
        at { room in
            room.focusedID = room.calls[call].id
            room.calls[call].state = .listening
            if !key { room.answering = .init(callID: room.calls[call].id, since: .now) }
        }
        earcon(key ? .listening : .yourTurn)
        if key { keys("⌥ Space", for: 0.45 + Double(samples.count) / Self.sampleRate) }
        time += 0.3
        if !key { at { $0.answering?.hearing = true } }
        lines.append((time, time + Double(samples.count) / Self.sampleRate, nil))
        time += place(samples, at: time) + 0.15
        earcon(.sent)
        at { $0.answering = nil }
    }

    /// You talk to `call`. When `from` heard you instead, the floor moves to `call`: it gets what you said after its
    /// name (`sent`).
    func you(_ text: String, to call: Int, from heard: Int? = nil, sent: String? = nil, key: Bool = false) async throws {
        try await talk(text, to: heard ?? call, key: key, language: Demo.agents[call].spokenLanguage)
        at { room in
            let target = room.calls[call]
            if let heard {
                let source = room.calls[heard]
                source.state = .ready
                room.focusedID = target.id
            }
            target.lines.append(.init(role: .you, text: sent ?? text))
            target.state = .thinking
        }
    }

    /// You say yes to everything until `call`'s turn ends.
    func approveAll(_ text: String, _ request: ApprovalRequest, by call: Int) async throws {
        try await talk(text, to: call, key: false, language: .english)
        at { room in
            let call = room.calls[call]
            call.pendingApproval = nil
            for phrase in [Phrase.allowingAll, .approved(.allowOnce, action: request.summary)] {
                call.lines.append(.init(role: .info, text: phrase.text(in: .english)))
            }
            call.state = .thinking
        }
    }

    /// The agent's answer, sentence by sentence as Lair speaks it.
    func agent(_ call: Int, says text: String, after thinking: Double) async throws {
        at { $0.calls[call].state = .thinking }
        time += thinking
        at { $0.calls[call].lines.append(.init(role: .agent, text: text)) }
        let start = time
        try await speak(text, by: call)
        reveals.append((call, start, time, text))
        at { $0.calls[call].state = .ready }
        time += 0.3
    }

    /// Something Lair itself says in a call, in the agent's voice; it isn't in the transcript.
    func lair(_ call: Int, _ phrase: Phrase, then end: Call.State) async throws {
        try await speak(phrase.text(in: .english), by: call)
        at { $0.calls[call].state = end }
        time += 0.2
    }

    private func speak(_ text: String, by call: Int) async throws {
        var splitter = SentenceSplitter()
        for sentence in splitter.feed(text) + [splitter.flush()].compactMap(\.self) {
            let samples = try await speech(of: call, sentence)
            at { room in
                room.calls[call].state = .speaking
                room.speaking = sentence
            }
            lines.append((time, time + Double(samples.count) / Self.sampleRate, call))
            time += place(samples, at: time)
        }
        at { $0.speaking = nil }
    }

    private func speech(of call: Int, _ text: String) async throws -> [Float] {
         try await voice.speech(for: text, voice: Demo.agents[call].voice, language: Demo.agents[call].spokenLanguage)
    }

    /// Adds a clip to the sound track; returns its length in seconds.
    @discardableResult private func place(_ samples: [Float], at time: Double) -> Double {
        let start = Int(time * Self.sampleRate)
        if audio.count < start + samples.count { audio += Array(repeating: 0, count: start + samples.count - audio.count) }
        for (offset, sample) in samples.enumerated() { audio[start + offset] += sample }
        return Double(samples.count) / Self.sampleRate
    }

    /// When each card starts, to pick stills with `--demo-frame`.
    var outline: String {
        (cards.map { String(format: "%5.1f s  \($0.card)", $0.start) } + [String(format: "%5.1f s  end", time)]).joined(separator: "\n")
    }

    func stage(at time: Double) -> Stage {
        var stage = Stage()
        for shot in shots where shot.start <= time {
            let eased = Self.ease(shot.start, shot.end, time)
            let (from, zoom) = stage.camera
            stage.camera = (CGPoint(x: from.x + (shot.focus.x - from.x) * eased, y: from.y + (shot.focus.y - from.y) * eased),
                            zoom + (shot.zoom - zoom) * eased)
        }
        for change in windows where change.at <= time {
            stage.open[change.window] = change.open ? time - change.at : nil
        }
        stage.keys = keyPresses.last { $0.start <= time && time < $0.end }?.keys
        return stage
    }

    /// Ease-in-out progress of a move from `start` to `end`, at `time`.
    private static func ease(_ start: Double, _ end: Double, _ time: Double) -> Double {
        let progress = end > start ? min(1, (time - start) / (end - start)) : 1
        return progress < 0.5 ? 2 * progress * progress : 1 - pow(-2 * progress + 2, 2) / 2
    }

    /// The room just before the island last changed shape, and how long ago that was; nil once it has settled.
    func islandChange(at time: Double) -> (before: Room, elapsed: Double)? {
        guard let change = islandChanges.last(where: { $0 <= time }), time - change < DemoIsland.settling else { return nil }
        return (room(at: change - 0.001), time - change)
    }

    private func findIslandChanges() -> [Double] {
        var last: String?
        return Set(steps.map(\.at)).sorted().filter { moment in
            let shape = IslandView(room: room(at: moment), model: DemoIsland.model).shapeID
            defer { last = shape }
            return last != nil && last != shape
        }
    }

    func room(at time: Double) -> Room {
        let room = Room(config: LairConfig(agents: Demo.agents))
        room.readiness = .ready
        // Steps scheduled ahead with `after` land in time order, not in the order they were written.
        for step in steps.enumerated().sorted(by: { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) })
        where step.element.at <= time {
            step.element.apply(room)
        }
        for reveal in reveals where reveal.start <= time && time < reveal.end {
            let call = room.calls[reveal.call]
            guard let index = call.lines.lastIndex(where: { $0.role == .agent && $0.text == reveal.text }) else { continue }
            let words = reveal.text.split(separator: " ")
            let shown = Int((Double(words.count) * (time - reveal.start) / (reveal.end - reveal.start)).rounded(.up))
            call.lines[index].text = words.prefix(max(1, shown)).joined(separator: " ")
        }
        let meter = LevelMeter()
        let window = Int(0.03 * Script.sampleRate)
        let center = Int(time * Script.sampleRate)
        if center - window >= 0, center + window < audio.count {
            meter.set(LevelMeter.rms(Array(audio[(center - window)..<(center + window)])))
        }
        room.meterOverride = meter
        return room
    }
}

/// One frame of the video: the desktop with Lair's island and panel, seen through a camera that moves in on what
/// matters, or a card; the keys sit on top, unzoomed.
private struct DemoFrame: View {
    let room: Room
    let stage: Stage
    let time: Double
    /// The island's last change of shape, while it's still moving.
    let island: (before: Room, elapsed: Double)?
    let cards: [ShownCard]
    let talkers: Talkers

    var body: some View {
        ZStack(alignment: .topLeading) {
            camera(desktop)
            // The wallpaper left of the panel, below the island.
            TalkerBadge(talkers: talkers, meter: room.meterOverride)
                .frame(width: 756)
                .offset(y: 290)
            if let keys = stage.keys {
                KeyCaps(keys: keys).frame(width: 756).offset(y: 640)
            }
            ForEach(Array(cards.enumerated()), id: \.offset) { _, shown in
                CardView(shown: shown, talkers: talkers, meter: room.meterOverride).opacity(shown.opacity)
            }
        }
        .frame(width: Demo.canvas.width, height: Demo.canvas.height, alignment: .topLeading)
        .clipped()
        .environment(\.renderTime, time)
        .environment(\.colorScheme, .dark)
    }

    /// Scales the desktop around the camera's focus, never showing past its edges.
    private func camera(_ content: some View) -> some View {
        let (focus, zoom) = stage.camera
        let size = Demo.canvas
        let x = min(0, max(size.width - size.width * zoom, size.width / 2 - focus.x * zoom))
        let y = min(0, max(size.height - size.height * zoom, size.height / 2 - focus.y * zoom))
        return content
            .scaleEffect(zoom, anchor: .topLeading)
            .offset(x: x, y: y)
    }

    private var desktop: some View {
        ZStack(alignment: .topLeading) {
            wallpaper
            menuBar
            if let opened = stage.open[.panel] {
                RoomView(room: room)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.55), radius: 30, y: 12)
                    .offset(x: Demo.panelOrigin.x, y: Demo.panelOrigin.y)
                    .appearing(opened)
            }
            DemoIsland(room: room, change: island)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(width: Demo.canvas.width, height: Demo.canvas.height, alignment: .topLeading)
    }

    /// A quiet night blue, drifting a little so the desktop feels alive, with a fine grain so the gradient doesn't band.
    private var wallpaper: some View {
        let drift = Float(sin(time * 0.15) * 0.06)
        return ZStack {
            mesh(drift)
            Image(decorative: Self.grain, scale: 2)
                .resizable(resizingMode: .tile)
                .opacity(0.035)
        }
    }

    /// Gray noise from a fixed seed, so every render of the video is the same.
    private static let grain: CGImage = {
        let size = 256
        var seed: UInt32 = 0x2545F491
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        for i in 0..<(size * size) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let value = UInt8(seed >> 24)
            pixels[i * 4] = value; pixels[i * 4 + 1] = value; pixels[i * 4 + 2] = value
        }
        let context = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }()

    private func mesh(_ drift: Float) -> some View {
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5], [0.45 + drift, 0.55 - drift], [1, 0.5],
            [0, 1], [0.5, 1], [1, 1],
        ], colors: [
            Color(red: 0.05, green: 0.07, blue: 0.15), Color(red: 0.08, green: 0.11, blue: 0.23), Color(red: 0.12, green: 0.14, blue: 0.28),
            Color(red: 0.05, green: 0.09, blue: 0.19), Color(red: 0.12, green: 0.20, blue: 0.36), Color(red: 0.20, green: 0.24, blue: 0.42),
            Color(red: 0.03, green: 0.05, blue: 0.11), Color(red: 0.10, green: 0.17, blue: 0.30), Color(red: 0.27, green: 0.29, blue: 0.45),
        ])
    }

    private var menuBar: some View {
        HStack(spacing: 18) {
            Image(systemName: "apple.logo")
            Text("Finder").fontWeight(.semibold)
            ForEach(["File", "Edit", "View", "Go", "Window", "Help"], id: \.self) { Text($0) }
            Spacer()
            MenuBarIcon(room: room)
                .foregroundStyle(.white)
                .frame(width: 28, height: 22)
                .background(stage.open[.panel] == nil ? .clear : .white.opacity(0.22), in: RoundedRectangle(cornerRadius: 5))
            // Fixed width, so the Lair icon sits exactly at Demo.menuIcon.
            HStack(spacing: 12) {
                Image(systemName: "battery.75percent")
                Image(systemName: "wifi")
                Text("Tue 10:24 AM").fixedSize()
            }
            .frame(width: 150, alignment: .trailing)
        }
        .font(.system(size: 13))
        .foregroundStyle(.white.opacity(0.92))
        .padding(.leading, 18).padding(.trailing, 14)
        .frame(width: Demo.canvas.width, height: Demo.notch.height)
        .background(.black.opacity(0.22))
    }
}

private extension View {
    /// Fades and settles in over its first moments.
    func appearing(_ elapsed: Double, duration: Double = 0.22) -> some View {
        let progress = min(1, elapsed / duration)
        return opacity(progress).scaleEffect(0.97 + 0.03 * progress, anchor: .top)
    }
}

/// The real island on a Mac with a notch. The app animates it from one shape to the next; still frames can't, so the
/// old shape shrinks away while the new one grows out of the notch.
private struct DemoIsland: View {
    static let settling = 0.3
    static let model: IslandModel = {
        let model = IslandModel()
        model.metrics = .init(notch: true, width: Demo.notch.width, height: Demo.notch.height, top: 0)
        return model
    }()

    let room: Room
    let change: (before: Room, elapsed: Double)?

    var body: some View {
        let progress = min(1, (change?.elapsed ?? Self.settling) / Self.settling)
        let eased = 1 - pow(1 - progress, 3)
        ZStack(alignment: .top) {
            UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10, style: .continuous)
                .fill(.black)
                .frame(width: Demo.notch.width, height: Demo.notch.height)
            if let change {
                IslandView(room: change.before, model: Self.model)
                    .scaleEffect(x: 1 - 0.15 * eased, y: 1 - 0.4 * eased, anchor: .top)
                    .opacity(1 - eased)
            }
            IslandView(room: room, model: Self.model)
                .scaleEffect(x: 0.85 + 0.15 * eased, y: 0.6 + 0.4 * eased, anchor: .top)
                .opacity(min(1, eased * 1.6))
        }
    }
}

/// The keys being pressed, shown the way screencasts do.
private struct KeyCaps: View {
    let keys: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(keys.split(separator: " ").map(String.init), id: \.self) { key in
                Text(key)
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(minWidth: 46, minHeight: 46)
                    .padding(.horizontal, key.count > 1 ? 14 : 0)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.25)))
            }
        }
    }
}

/// A full-screen scene without Lair.
enum DemoCard: Equatable {
    static let fade = 0.35
    case film(Film, from: Double), team, title(String), end
}

struct Talkers {
    var last: Int?
    var talking = false
    /// Whether that was after the last card: a new scene starts with nobody.
    var sinceCard = false
    /// Seconds since each agent was named.
    var introduced: [Int: Double] = [:]
    /// How long ago they stopped.
    var sinceTalking = 0.0
}

/// The opening, filmed: you at the keyboard, then talking to your Mac. A real person, so nobody takes you for one of the agents.
/// The clips are generated and not in the repo; `LAIR_DEMO_FILM` is their folder.
@MainActor enum Film: String {
    case before, after

    private static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LAIR_DEMO_FILM"] ?? "film")
    private static var generators: [Film: AVAssetImageGenerator] = [:]

    func frame(at time: Double) -> CGImage? {
        let generator = Self.generators[self] ?? {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: Self.folder.appending(path: "\(rawValue).mp4")))
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            Self.generators[self] = generator
            return generator
        }()
        return try? generator.copyCGImage(at: CMTime(seconds: min(time, 9.9), preferredTimescale: 600), actualTime: nil)
    }

    /// The clip's sound, from a mono wav at the script's rate beside it.
    static func sound(of film: Film) throws -> [Float] {
        let file = try AVAudioFile(forReading: folder.appending(path: "\(film.rawValue).wav"))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
}

private struct FilmView: View {
    let film: Film
    let time: Double

    var body: some View {
        if let frame = film.frame(at: time) {
            Image(decorative: frame, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
        }
    }
}

/// Beside the panel: who is talking, large, so nobody has to work it out from the voice.
private struct TalkerBadge: View {
    let talkers: Talkers
    let meter: LevelMeter?

    var body: some View {
        VStack(spacing: 26) {
            Group {
                if let index = talkers.last {
                    Orb(color: Color(hex: Demo.agents[index].color), state: talkers.talking ? .speaking : .ready,
                        meter: talkers.talking ? meter : nil)
                        .frame(width: 150, height: 150)
                } else {
                    // A microphone, not an orb: you aren't one of the agents.
                    Image(systemName: "mic.fill").font(.system(size: 84, weight: .medium))
                }
            }
            .frame(height: 190)
            VStack(spacing: 4) {
                Text(talkers.last.map { Demo.agents[$0].name } ?? "You").font(.system(size: 38, weight: .semibold))
                Text(talkers.last.flatMap { Demo.agents[$0].role } ?? " ").font(.system(size: 23)).foregroundStyle(.white.opacity(0.65))
            }
        }
        .foregroundStyle(.white)
        .opacity(!talkers.sinceCard ? 0 : 1 - 0.4 * min(1, talkers.sinceTalking / 0.3))
    }
}

struct ShownCard {
    let card: DemoCard
    let elapsed: Double
    let opacity: Double
}

private struct CardView: View {
    let shown: ShownCard
    let talkers: Talkers
    let meter: LevelMeter?

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.033, blue: 0.045)
            EllipticalGradient(colors: [Color(red: 0.25, green: 0.30, blue: 0.48).opacity(0.28), .clear],
                               center: UnitPoint(x: 0.5, y: 0.42), endRadiusFraction: 0.62)
            switch shown.card {
            case .film(let film, let start):
                FilmView(film: film, time: start + shown.elapsed).frame(width: Demo.canvas.width, height: Demo.canvas.height).clipped()
            case .team: team
            case .title(let text):
                Text(text)
                    .font(.system(size: 72, weight: .semibold))
                    .tracking(-1.5)
                    .scaleEffect(1 + 0.012 * shown.elapsed)
            case .end: end
            }
        }
        .foregroundStyle(.white)
        .frame(width: Demo.canvas.width, height: Demo.canvas.height)
    }

    /// Lair, and your team as you name it.
    private var team: some View {
        VStack(spacing: 84) {
            HStack(spacing: 20) {
                AppIcon()
                    .frame(width: 1024, height: 1024)
                    .scaleEffect(76.0 / 1024)
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                Text("Lair").font(.system(size: 60, weight: .semibold)).tracking(-1)
            }
            HStack(spacing: 40) {
                ForEach(Demo.agents.indices, id: \.self) { index in
                    let since = talkers.introduced[index] ?? 0
                    let shown = 1 - pow(1 - min(1, since / 0.7), 3)
                    VStack(spacing: 7) {
                        Orb(color: Color(hex: Demo.agents[index].color), state: .ready)
                            .frame(width: 112, height: 112)
                            .padding(.bottom, 22)
                        Text(Demo.agents[index].name).font(.system(size: 34, weight: .semibold))
                        Text(Demo.agents[index].role ?? "").font(.system(size: 23)).foregroundStyle(.white.opacity(0.6))
                    }
                    .frame(width: 260)
                    .opacity(shown)
                    .offset(y: 26 * (1 - shown))
                }
            }
        }
    }

    private var end: some View {
        VStack(spacing: 0) {
            AppIcon()
                .frame(width: 1024, height: 1024)
                .scaleEffect(132.0 / 1024)
                .frame(width: 132, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .padding(.bottom, 40)
            Text("Talk to your coding agents.").font(.system(size: 72, weight: .semibold)).tracking(-1.5)
            Text("Lair for Mac. Free and open source.")
                .font(.system(size: 28)).foregroundStyle(.white.opacity(0.6)).padding(.top, 18)
            Text("lair.hacklee.dev").font(.system(size: 28, weight: .medium)).padding(.top, 34)
        }
    }
}
