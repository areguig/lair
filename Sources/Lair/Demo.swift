import AVFoundation
import LairCore
import LairMCP
import LairVoice
import SwiftUI

/// `Lair --demo <folder>` renders the demo video from a script: a team of demo agents on a Mac, the real Lair
/// views and the real on-device voices. It writes demo.mov (picture), demo.wav (sound) and loop.txt (the moments the
/// README's short loop keeps, for ffmpeg); scripts/demo.sh turns them into the site's video and that loop.
@MainActor enum Demo {
    static let fps = 30
    static let canvas = CGSize(width: 1440, height: 900)
    static let scale: CGFloat = 4.0 / 3
    /// Your voice: one that speaks both languages, since you switch between them mid-conversation.
    static let you = "charles"
    static let atlas = 0, iris = 1, margot = 2, omp = 3
    static let agents = [
        AgentConfig(id: "atlas", name: "Atlas", preset: .claude, voice: Voices.defaultName(), color: "#D97757", directory: "~/dev/trips"),
        AgentConfig(id: "iris", name: "Iris", preset: .codex, voice: "jane", color: "#C566E0", directory: "~/dev/trips"),
        {
            var margot = AgentConfig(id: "margot", name: "Margot", preset: .claude, voice: "estelle", color: "#3FB68B",
                                     directory: "~/dev/trips")
            margot.language = .french
            return margot
        }(),
    ]
    /// The omp session that joins from the terminal, after `agents`.
    static let guest = Guest(id: "demo", name: "omp", client: "omp-coding-agent", folder: URL(fileURLWithPath: "/Users/me/dev/landing-page"))
    static let guestVoice = "george"

    // Where things are on the desktop, in points.
    static let notch = CGSize(width: 200, height: 32)
    static let menuIcon = CGPoint(x: canvas.width - 196, y: 16)
    /// The panel is 480 × 580 pt: under the menu icon, kept inside the screen.
    static let panelOrigin = CGPoint(x: min(menuIcon.x - 240, canvas.width - 480 - 8), y: 38)
    static let panelFocus = CGPoint(x: panelOrigin.x + 240, y: 300)
    static let islandFocus = CGPoint(x: canvas.width / 2, y: 200)
    /// The editor or terminal: below the island, beside the panel.
    static let windowOrigin = CGPoint(x: 226, y: 236)
    /// The agents in the panel's sidebar, in `agents` order, and its keyboard button, measured from a frame.
    static let rows = (0..<3).map { CGPoint(x: panelOrigin.x + 112, y: panelOrigin.y + 52 + 39 * CGFloat($0)) }
    static let keyboardButton = CGPoint(x: panelOrigin.x + 380, y: panelOrigin.y + 534)

    static func run(into folder: URL) async throws {
        let voice = VoiceModels()
        defer { voice.stopSpeech() }
        try await voice.load(warmUpVoice: you)
        let script = Script(voice: voice)
        try await story(script)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await writeVideo(script, to: folder.appending(path: "demo.mov"))
        try writeSound(script, to: folder.appending(path: "demo.wav"))
        try script.loop.write(to: folder.appending(path: "loop.txt"), atomically: true, encoding: .utf8)
        print(script.outline)
    }

    /// The video: one work session, each scene showing something else Lair does, the way the app does it.
    private static func story(_ s: Script) async throws {
        s.cursor(to: CGPoint(x: 900, y: 640), over: 0)
        s.at { room in
            room.calls[atlas].details = "Sonnet 5.6"
            room.calls[iris].details = "gpt-6-luna"
            room.calls[margot].details = "Haiku 5.5"
        }
        s.window(.editor)
        s.show(.window)
        s.camera(to: islandFocus, zoom: 1.4, over: 0)

        try await s.keepInLoop {
            s.caption("Hold ⌥Space once…")
            s.wait(0.6)
            try await s.you("Fix the date bug on the trips page, and test it in the background.", to: atlas, key: true)
            try await s.agent(atlas, says: "On it. I'll come back when it's done.", after: 0.6)
            s.caption("…then just talk. Say a name to switch agent")
            try await s.you("Iris, which screen is still missing?", to: iris, from: atlas, sent: "which screen is still missing?")
            try await s.agent(iris, says: "Only the empty state. It's on the list.", after: 0.6)
            s.caption("No key, no click. In English or French")
            try await s.you("Margot, où en est la traduction ?", to: margot, from: iris, sent: "où en est la traduction ?")
            try await s.agent(margot, says: "Il reste deux écrans à traduire.", after: 0.6)
        }
        s.wait(0.3)

        s.caption("They call you back")
        s.earcon(.done)
        s.at { $0.calls[atlas].unread = true }
        s.wait(0.2)
        try await s.announce(atlas, "Atlas is done.")
        s.camera(to: panelFocus, zoom: 1.15, over: 0.8)
        s.cursor(to: menuIcon, over: 0.7)
        s.wait(0.75)
        s.click()
        s.show(.panel)
        s.wait(0.3)
        s.focus(atlas, rows[atlas])
        s.at { $0.calls[atlas].lines.append(.init(role: .info, text: Phrase.backWithNews.text(in: .english))) }
        try await s.agent(atlas, says: "Fixed, and all 412 tests pass. Shall I open a pull request?", after: 0.1)
        try await s.you("Yes, go ahead.", to: atlas)

        let request = ApprovalRequest(id: "pr", tool: "Bash", summary: "gh pr create --fill", spoken: "run a command", canAlwaysAllow: true)
        s.caption("Nothing happens without your OK")
        s.wait(0.6)
        s.earcon(.needsYou)
        s.at { $0.calls[atlas].pendingApproval = request }
        try await s.lair(atlas, .needsOK(agent: "Atlas", action: request.spoken, canAlwaysAllow: true), then: .waiting)
        try await s.approve("Yes.", request, by: atlas)
        try await s.agent(atlas, says: "The pull request is open.", after: 0.7,
                          showing: "https://github.com/example/trips/pull/42")

        s.caption("Agents pass work to each other")
        try await s.you("Ask Iris to review it.", to: iris, from: atlas, passedOn: true)
        try await s.agent(iris, says: "It looks good. I'd add one more test, for time zones.", after: 0.7)

        s.caption("Talk over an agent to cut it off")
        try await s.you("Atlas, how long would that test take?", to: atlas, from: iris, sent: "how long would that test take?")
        try await s.agent(atlas, says: "Not long. First I'd look at how the other date tests are set up, then I'd write one for each time zone, and then",
                          after: 0.6, cutOffAfter: 3.6)
        try await s.you("Just put it on the list.", to: atlas, key: true)
        try await s.agent(atlas, says: "Okay, it's on the list.", after: 0.6)
        s.wait(0.3)

        s.hide(.panel)
        s.caption("Agents in your terminal can ask you too")
        s.window(.asking)
        s.camera(to: islandFocus, zoom: 1.4, over: 0.8)
        s.cursor(to: CGPoint(x: 900, y: 640), over: 0.8)
        s.wait(0.9)
        let question = "What color should the Book button be?", choices = ["Blue", "Green", "Coral"]
        s.earcon(.needsYou)
        s.at { room in
            let call = room.call(for: guest)
            call.questionText = question
            call.questionChoices = choices
            call.questionSince = .now
            call.questionDeadline = .now + 120
            room.focusedID = call.id
        }
        try await s.lair(omp, .asks(speaker: Speakable.name(guest.name)),
                         then: .waiting, followedBy: question + " " + Choices.spoken(choices, after: question, language: .english)!)
        try await s.answer("The blue one.", picking: Choices.pick("The blue one.", from: choices, language: .english)!, of: omp)
        s.window(.answered)
        s.wait(1.2)

        s.caption("Switch model by voice")
        s.camera(to: panelFocus, zoom: 1.15, over: 0.8)
        s.cursor(to: menuIcon, over: 0.7)
        s.wait(0.75)
        s.click()
        s.show(.panel)
        s.wait(0.3)
        s.focus(atlas, rows[atlas])
        try await s.you("Switch to Opus.", to: atlas, key: true)
        s.wait(0.3)
        s.at { room in
            room.calls[atlas].lines.append(.init(role: .info, text: Phrase.switchedModel("opus").text(in: .english)))
            room.calls[atlas].details = "Opus 5.6"
        }
        try await s.lair(atlas, .switchedModel("opus"), then: .ready)
        s.wait(0.3)

        s.caption("Take the conversation to the keyboard…")
        s.cursor(to: keyboardButton, over: 0.6)
        s.wait(0.65)
        s.click()
        s.at { room in
            room.calls[atlas].state = .offline
            room.calls[atlas].atKeyboard = "demo"
        }
        s.wait(0.5)
        s.window(.resumed)
        s.cursor(to: CGPoint(x: 700, y: 560), over: 0.7)
        s.wait(1.3)
        s.window(.typing)
        s.wait(1.4)
        s.window(.worked)
        s.wait(1.8)
        s.caption("…and back to voice. It remembers both")
        s.window(.quitting)
        s.wait(0.9)
        s.at { room in
            let call = room.calls[atlas]
            call.atKeyboard = nil
            call.state = .ready
            call.lines = [.init(role: .info, text: "Back from the keyboard")]
        }
        s.wait(0.9)
        try await s.you("Where were we?", to: atlas, key: true)
        try await s.agent(atlas, says: "You just added the time zone test at the keyboard. All 413 tests pass.", after: 0.7)

        s.caption("In a meeting? It writes instead")
        try await s.you("Go silent.", to: atlas)
        s.wait(0.3)
        s.at { room in
            room.setSilent(true)
            room.calls[atlas].lines.append(.init(role: .info, text: Phrase.silentOn.text(in: .english)))
            room.calls[atlas].state = .ready
        }
        s.wait(2.4)

        s.caption(nil)
        s.show(.endCard)
        s.wait(4)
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

        var errorDescription: String? {
            switch self {
            case .notTimes(let text): "“\(text)” isn't a list of seconds, such as 3,12.5"
            case .pastTheEnd(let times, let length): "\(times.map { "\($0)" }.joined(separator: ", ")) s is past the end, at \(length) s"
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

    /// `Lair --demo-frame <seconds>[,<seconds>…] <folder>`: stills, to check scenes without rendering the video.
    static func writeFrames(at times: [Double], into folder: URL) async throws {
        let voice = VoiceModels()
        defer { voice.stopSpeech() }
        try await voice.load(warmUpVoice: you)
        let script = Script(voice: voice)
        try await story(script)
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
                                                        caption: script.caption(at: time), time: time,
                                                        island: script.islandChange(at: time)))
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

/// What's on screen at one moment, besides the room: the camera, the cursor, the open windows, the keys held.
struct Stage {
    enum Window { case window, panel, endCard }

    /// Starts on the whole canvas.
    var camera = (focus: CGPoint(x: 720, y: 450), zoom: 1.0)
    var cursor = CGPoint.zero
    /// Seconds since the last click, for its ripple.
    var sinceClick: Double?
    /// Seconds each window has been open.
    var open: [Window: Double] = [:]
    /// What the editor or terminal window shows.
    var window = DeskWindow.editor
    var keys: String?
}

/// Builds the demo's timeline: room changes, screen changes, captions and sounds placed on one track.
@MainActor final class Script {
    static let sampleRate = 24_000.0

    private(set) var time = 0.0
    private(set) var audio: [Float] = []
    private var steps: [(at: Double, apply: (Room) -> Void)] = []
    private var captions: [(at: Double, text: String?)] = []
    /// Agent lines that appear word by word while they are spoken.
    private var reveals: [(call: Int, start: Double, end: Double, text: String)] = []
    private var moves: [(start: Double, end: Double, to: CGPoint)] = []
    private var shots: [(start: Double, end: Double, focus: CGPoint, zoom: Double)] = []
    private var clicks: [Double] = []
    private var windows: [(at: Double, window: Stage.Window, open: Bool)] = []
    private var keyPresses: [(start: Double, end: Double, keys: String)] = []
    private var contents: [(at: Double, window: DeskWindow)] = []
    private var kept: [(start: Double, end: Double)] = []
    /// When the island takes another shape, worked out once the story is told.
    private lazy var islandChanges = findIslandChanges()
    private let voice: VoiceModels

    init(voice: VoiceModels) {
        self.voice = voice
    }

    func wait(_ seconds: Double) { time += seconds }
    func at(_ apply: @escaping (Room) -> Void) { steps.append((time, apply)) }
    /// A room change `delay` seconds from now, while the script carries on.
    func after(_ delay: Double, _ apply: @escaping (Room) -> Void) { steps.append((time + delay, apply)) }
    func caption(_ text: String?) { captions.append((time, text)) }
    func cursor(to point: CGPoint, over seconds: Double) { moves.append((time, time + seconds, point)) }
    func camera(to focus: CGPoint, zoom: Double, over seconds: Double) { shots.append((time, time + seconds, focus, zoom)) }
    func show(_ window: Stage.Window) { windows.append((time, window, true)) }
    func hide(_ window: Stage.Window) { windows.append((time, window, false)) }
    func window(_ content: DeskWindow) { contents.append((time, content)) }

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

    func click() {
        clicks.append(time)
        place(Self.click, at: time)
    }

    func earcon(_ earcon: Earcon) {
        place(Earcons.samples(for: earcon, sampleRate: Self.sampleRate).map { $0 * 0.6 }, at: time)
    }

    /// Clicks an agent in the sidebar.
    func focus(_ call: Int, _ row: CGPoint) {
        cursor(to: row, over: 0.6)
        wait(0.65)
        click()
        at { room in
            room.focusedID = room.calls[call].id
            room.calls[call].unread = false
        }
        wait(0.25)
    }

    /// Your voice, heard by `call`: with the key held, or on its own right after the agent spoke.
    private func talk(_ text: String, to call: Int, key: Bool, language: Language) async throws {
        let samples = try await voice.speech(for: text, voice: Demo.you, language: language)
        at { room in
            room.focusedID = room.calls[call].id
            room.calls[call].state = .listening
            if !key { room.answering = .init(callID: room.calls[call].id, since: .now) }
        }
        earcon(key ? .listening : .yourTurn)
        if key { keys("⌥ Space", for: 0.45 + Double(samples.count) / Self.sampleRate) }
        time += 0.3
        if !key { at { $0.answering?.hearing = true } }
        time += place(samples, at: time) + 0.15
        earcon(.sent)
        at { $0.answering = nil }
    }

    /// You talk to `call`. When `from` heard you instead, the floor moves to `call`: it gets what you said after its
    /// name (`sent`), or everything, with a word on where it comes from (`passedOn`).
    func you(_ text: String, to call: Int, from heard: Int? = nil, sent: String? = nil, passedOn: Bool = false,
             key: Bool = false) async throws {
        let language = Demo.agents[heard ?? call].spokenLanguage
        try await talk(text, to: heard ?? call, key: key, language: Demo.agents[call].spokenLanguage)
        at { room in
            let target = room.calls[call]
            if let heard {
                let source = room.calls[heard]
                source.state = .ready
                if passedOn {
                    source.lines.append(.init(role: .info, text: Phrase.passedOn(to: target.agent.name).text(in: language)))
                    target.lines.append(.init(role: .info, text: Phrase.relayedFrom(agent: source.agent.name, withAnswer: true).text(in: language)))
                }
                room.focusedID = target.id
            }
            target.lines.append(.init(role: .you, text: sent ?? text))
            target.state = .thinking
        }
        if passedOn, let heard {
            try await announce(heard, Phrase.askingAgent(Demo.agents[call].name).text(in: language))
        }
    }

    /// You say yes to what `call` wants to do.
    func approve(_ text: String, _ request: ApprovalRequest, by call: Int) async throws {
        try await talk(text, to: call, key: false, language: .english)
        at { room in
            room.calls[call].pendingApproval = nil
            room.calls[call].lines.append(.init(role: .info, text: Phrase.approved(.allowOnce, action: request.summary).text(in: .english)))
            room.calls[call].state = .thinking
        }
    }

    /// You answer a terminal session's question.
    func answer(_ text: String, picking choice: String, of call: Int) async throws {
        try await talk(text, to: call, key: false, language: .english)
        at { room in
            let call = room.calls[call]
            call.lines += [.init(role: .agent, text: call.questionText ?? ""), .init(role: .you, text: choice)]
            call.questionText = nil
            call.questionChoices = []
            call.state = .ready
        }
    }

    /// The agent's answer, sentence by sentence as Lair speaks it. `showing` is a link it shows instead of saying;
    /// `cutOffAfter` is when you talk over it, in seconds.
    func agent(_ call: Int, says text: String, after thinking: Double, showing link: String? = nil,
               cutOffAfter limit: Double? = nil) async throws {
        at { $0.calls[call].state = .thinking }
        time += thinking
        at { $0.calls[call].lines.append(.init(role: .agent, text: text)) }
        let start = time
        try await speak(text, by: call, limit: limit)
        reveals.append((call, start, time, text))
        at { room in
            if let link, let last = room.calls[call].lines.indices.last {
                room.calls[call].lines[last] = Snapshot.agentLine("\(text) <show>\(link)</show>")
            }
            if limit != nil { room.calls[call].lines.append(.init(role: .info, text: Phrase.youCutIn.text(in: .english))) }
            room.calls[call].state = .ready
        }
        if limit == nil { time += 0.3 }
    }

    /// Something Lair itself says in a call, in the agent's voice; it isn't in the transcript.
    func lair(_ call: Int, _ phrase: Phrase, then end: Call.State, followedBy text: String = "") async throws {
        try await speak((phrase.text(in: .english) + " " + text).trimmingCharacters(in: .whitespaces), by: call)
        at { $0.calls[call].state = end }
        time += 0.2
    }

    private func speak(_ text: String, by call: Int, limit: Double? = nil) async throws {
        let end = limit.map { time + $0 } ?? .infinity
        var splitter = SentenceSplitter()
        for sentence in splitter.feed(text) + [splitter.flush()].compactMap(\.self) {
            guard time < end else { break }
            var samples = try await speech(of: call, sentence)
            if end < .infinity { samples = Array(samples.prefix(Int((end - time) * Self.sampleRate))) }
            at { room in
                room.calls[call].state = .speaking
                room.speaking = sentence
            }
            time += place(samples, at: time)
        }
        at { $0.speaking = nil }
    }

    private func speech(of call: Int, _ text: String) async throws -> [Float] {
        guard Demo.agents.indices.contains(call) else {
            return try await voice.speech(for: text, voice: Demo.guestVoice, language: .english)
        }
        return try await voice.speech(for: text, voice: Demo.agents[call].voice, language: Demo.agents[call].spokenLanguage)
    }

    /// One line from an agent that isn't in focus, in its own voice, as Lair says it.
    func announce(_ call: Int, _ text: String) async throws {
        time += place(try await speech(of: call, text), at: time) + 0.2
    }

    /// Adds a clip to the sound track; returns its length in seconds.
    @discardableResult private func place(_ samples: [Float], at time: Double) -> Double {
        let start = Int(time * Self.sampleRate)
        if audio.count < start + samples.count { audio += Array(repeating: 0, count: start + samples.count - audio.count) }
        for (offset, sample) in samples.enumerated() { audio[start + offset] += sample }
        return Double(samples.count) / Self.sampleRate
    }

    /// A soft trackpad click: a short decaying tick.
    private static let click: [Float] = (0..<Int(0.025 * sampleRate)).map { i in
        let t = Double(i) / sampleRate
        return Float(sin(2 * .pi * 2_400 * t) * exp(-t * 260) * 0.18)
    }

    /// When each caption starts, to pick stills with `--demo-frame`.
    var outline: String {
        (captions.map { String(format: "%5.1f s  %@", $0.at, $0.text ?? "(none)") }
            + clicks.map { String(format: "%5.1f s  click", $0) }
            + [String(format: "%5.1f s  end", time)]).joined(separator: "\n")
    }

    func caption(at time: Double) -> String? {
        captions.last { $0.at <= time }?.text
    }

    func stage(at time: Double) -> Stage {
        var stage = Stage()
        for move in moves where move.start <= time {
            let eased = Self.ease(move.start, move.end, time)
            let from = stage.cursor
            stage.cursor = CGPoint(x: from.x + (move.to.x - from.x) * eased, y: from.y + (move.to.y - from.y) * eased)
        }
        for shot in shots where shot.start <= time {
            let eased = Self.ease(shot.start, shot.end, time)
            let (from, zoom) = stage.camera
            stage.camera = (CGPoint(x: from.x + (shot.focus.x - from.x) * eased, y: from.y + (shot.focus.y - from.y) * eased),
                            zoom + (shot.zoom - zoom) * eased)
        }
        stage.sinceClick = clicks.last { $0 <= time }.map { time - $0 }
        for change in windows where change.at <= time {
            stage.open[change.window] = change.open ? time - change.at : nil
        }
        stage.window = contents.last { $0.at <= time }?.window ?? .editor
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
        var asked: Double?
        // Steps scheduled ahead with `after` land in time order, not in the order they were written.
        for step in steps.enumerated().sorted(by: { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) })
        where step.element.at <= time {
            step.element.apply(room)
            // A question's clock runs on the video's time, from the moment it was asked.
            for call in room.calls where call.questionDeadline != nil && asked == nil {
                asked = step.element.at
                call.questionDeadline = .now + 120 - (time - step.element.at)
                call.questionSince = call.questionDeadline! - 120
            }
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

/// One frame of the video: the desktop with Lair's island, a window, Lair's panel when open, and the
/// cursor, seen through a camera that moves in on what matters; the caption and keys sit on top, unzoomed.
private struct DemoFrame: View {
    let room: Room
    let stage: Stage
    let caption: String?
    let time: Double
    /// The island's last change of shape, while it's still moving.
    let island: (before: Room, elapsed: Double)?

    var body: some View {
        ZStack(alignment: .topLeading) {
            camera(desktop)
            if let keys = stage.keys {
                KeyCaps(keys: keys)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .offset(y: Demo.canvas.height - 164)
            }
            if let caption, stage.open[.endCard] == nil {
                Text(caption)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26).padding(.vertical, 13)
                    .background(.black.opacity(0.62), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: .center)
                    .offset(y: Demo.canvas.height - 92)
            }
            if let opened = stage.open[.endCard] {
                EndCard().appearing(opened, duration: 0.6)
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
            Dock()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 8)
            if let opened = stage.open[.window] {
                DeskWindowView(content: stage.window)
                    .offset(x: Demo.windowOrigin.x, y: Demo.windowOrigin.y)
                    .appearing(opened)
            }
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
            Cursor(sinceClick: stage.sinceClick)
                .offset(x: stage.cursor.x, y: stage.cursor.y)
        }
        .frame(width: Demo.canvas.width, height: Demo.canvas.height, alignment: .topLeading)
    }

    /// A slow dusk, drifting a little so the desktop feels alive, with a fine grain so the gradient doesn't band.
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
            Color(red: 0.12, green: 0.15, blue: 0.38), Color(red: 0.36, green: 0.22, blue: 0.52), Color(red: 0.62, green: 0.32, blue: 0.48),
            Color(red: 0.10, green: 0.24, blue: 0.46), Color(red: 0.78, green: 0.42, blue: 0.42), Color(red: 0.95, green: 0.62, blue: 0.42),
            Color(red: 0.06, green: 0.10, blue: 0.24), Color(red: 0.34, green: 0.20, blue: 0.40), Color(red: 0.88, green: 0.50, blue: 0.36),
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

private struct TrafficLights: View {
    var body: some View {
        HStack(spacing: 8) {
            ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                     Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { color in
                Circle().fill(color).frame(width: 12, height: 12)
            }
        }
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

/// The one app window of the desktop: your editor, or a terminal with an agent in it.
enum DeskWindow {
    case editor, asking, answered, resumed, typing, worked, quitting

    var title: String {
        switch self {
        case .editor: "TripsPage.tsx"
        case .asking, .answered: "landing-page — omp"
        case .resumed, .typing, .worked, .quitting: "trips — claude"
        }
    }

    var lines: [String] {
        switch self {
        case .editor: [
            "export function TripsPage({ trips }: Props) {",
            "  const next = trips.filter((trip) => trip.start > today());",
            "",
            "  return (",
            "    <Page title=\"Your trips\">",
            "      {next.map((trip) => (",
            "        <TripCard",
            "          key={trip.id}",
            "          title={trip.city}",
            "          dates={formatRange(trip.start, trip.end)}",
            "        />",
            "      ))}",
            "    </Page>",
            "  );",
            "}",
        ]
        case .asking: ["$ omp", "", "> Restyle the booking form", "", "• Read BookingForm.tsx", "• Read theme.css", "",
                       "• lair: ask", "  What color should the Book button be?"]
        case .answered: Self.asking.lines + ["  Blue", "", "• Edit BookingForm.tsx"]
        case .resumed: ["$ claude --resume", "", "> Just put it on the list.", "", "• Okay, it's on the list.", "", "> "]
        case .typing: Self.resumed.lines.dropLast() + ["> Actually, add the time zone test now"]
        case .worked: Self.typing.lines + ["", "• Added. All 413 tests pass.", "", "> "]
        case .quitting: Self.worked.lines.dropLast() + ["> /exit"]
        }
    }
}

private struct DeskWindowView: View {
    let content: DeskWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(content.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) { TrafficLights() }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(.white.opacity(0.06))
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(content.lines.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line)
                        .foregroundStyle(.white.opacity(line.hasPrefix(">") || line.hasPrefix("$") ? 0.95 : 0.68))
                }
            }
            .font(.system(size: 15, design: .monospaced))
            .padding(18)
            Spacer(minLength: 0)
        }
        .frame(width: 700, height: 460, alignment: .top)
        .background(Color(red: 0.09, green: 0.10, blue: 0.13))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .compositingGroup()
        .shadow(color: .black.opacity(0.5), radius: 28, y: 14)
    }
}

/// A Dock of generic apps, with Lair's own icon among them.
private struct Dock: View {
    private let apps: [(String, [Color])] = [
        ("folder.fill", [.blue, .cyan]), ("globe", [.indigo, .blue]), ("envelope.fill", [.blue, .teal]),
        ("calendar", [.red, .orange]), ("music.note", [.pink, .red]), ("photo.fill", [.orange, .yellow]),
        ("doc.text.fill", [.gray, .white]), ("terminal.fill", [.black, .gray]),
    ]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(apps, id: \.0) { symbol, colors in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                    .overlay(Image(systemName: symbol).font(.system(size: 24, weight: .medium)).foregroundStyle(.white))
                    .frame(width: 52, height: 52)
            }
            Divider().frame(height: 44).overlay(.white.opacity(0.3))
            AppIcon()
                .frame(width: 1024, height: 1024)
                .scaleEffect(52.0 / 1024)
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(8)
        .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.25)))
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

private struct Cursor: View {
    let sinceClick: Double?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let sinceClick, sinceClick < 0.4 {
                Circle()
                    .strokeBorder(.white.opacity(0.8 * (1 - sinceClick / 0.4)), lineWidth: 2)
                    .frame(width: 18 + sinceClick * 70, height: 18 + sinceClick * 70)
                    .offset(x: -(9 + sinceClick * 35), y: -(9 + sinceClick * 35))
            }
            Image(systemName: "cursorarrow")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(.black)
                .background(Image(systemName: "cursorarrow").font(.system(size: 24, weight: .black)).foregroundStyle(.white))
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                .offset(x: -5, y: -3)
        }
    }
}

private struct EndCard: View {
    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.035, blue: 0.05)
            RadialGradient(colors: [Color(red: 0.85, green: 0.47, blue: 0.34).opacity(0.25), .clear], center: .center,
                           startRadius: 0, endRadius: 520)
            VStack(spacing: 20) {
                AppIcon()
                    .frame(width: 1024, height: 1024)
                    .scaleEffect(120.0 / 1024)
                    .frame(width: 120, height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                Text("Lair").font(.system(size: 64, weight: .bold, design: .rounded))
                Text("Your coding agents, out loud.\nFree and open source. Speech stays on your Mac.")
                    .font(.system(size: 22, design: .rounded))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.7))
                Text("lair.hacklee.dev").font(.system(size: 26, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(.white)
        }
        .frame(width: Demo.canvas.width, height: Demo.canvas.height)
    }
}
