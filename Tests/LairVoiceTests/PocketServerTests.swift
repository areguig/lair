import Darwin
import Foundation
@testable import LairVoice
import Testing

struct PocketServerTests {
    private let app = URL(fileURLWithPath: "/Applications/Lair.app")

    @Test func theBundledEngineComesBeforeTheEnvironmentOne() {
        let found = PocketServer.binary(app: app, environment: ["LAIR_POCKET_TTS": "/tmp/pocket-tts"], exists: { _ in true })
        #expect(found?.path == "/Applications/Lair.app/Contents/Helpers/pocket-tts")
    }

    @Test func withoutABundledOneTheEnvironmentNamesIt() {
        let found = PocketServer.binary(app: app, environment: ["LAIR_POCKET_TTS": "/tmp/pocket-tts"], exists: { $0.path == "/tmp/pocket-tts" })
        #expect(found?.path == "/tmp/pocket-tts")
    }

    @Test func noEngineAnywhereIsNil() {
        #expect(PocketServer.binary(app: app, environment: [:], exists: { _ in false }) == nil)
        #expect(PocketServer.binary(app: app, environment: ["LAIR_POCKET_TTS": "/nope"], exists: { _ in false }) == nil)
    }

    @Test func servesOneModelOnLoopbackOnly() {
        #expect(PocketServer.arguments(port: 5123, model: "english_18m_2026-10", defaultVoice: "fantine")
            == ["serve", "--host", "127.0.0.1", "--port", "5123", "--language", "english_18m_2026-10", "--default-voice", "fantine"])
    }

    @Test func aFreePortIsOneYouCanListenOn() throws {
        let port = try PocketServer.freePort()
        #expect(port > 1024 && port <= 65535)
    }

    @Test func modelsLiveInLairsOwnFolder() {
        #expect(PocketServer.home.path.hasSuffix("Library/Application Support/Lair/pocket"))
    }
}

struct PocketLeftoverTests {
    private let binary = URL(fileURLWithPath: "/Applications/Lair.app/Contents/Helpers/pocket-tts")

    @Test func stopsOnlyAProcessRunningTheSameEngine() {
        #expect(PocketServer.shouldStop(pid: 42, pathOfPid: { _ in binary.path }, expectedBinary: binary))
        // The pid was reused by another program, or the process is gone.
        #expect(!PocketServer.shouldStop(pid: 42, pathOfPid: { _ in "/usr/bin/vim" }, expectedBinary: binary))
        #expect(!PocketServer.shouldStop(pid: 42, pathOfPid: { _ in nil }, expectedBinary: binary))
    }

    @Test func aSymlinkedNameForTheSameBinaryCounts() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let real = folder.appending(path: "pocket-tts")
        let link = folder.appending(path: "link")
        FileManager.default.createFile(atPath: real.path, contents: Data())
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(PocketServer.shouldStop(pid: 1, pathOfPid: { _ in real.resolvingSymlinksInPath().path }, expectedBinary: link))
    }

    @Test func thePidFileIsWrittenReadAndGone() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = PocketServer.pidFile(model: "english", in: home)
        #expect(file.lastPathComponent == "serve-english.pid")
        #expect(PocketServer.readPid(from: file) == nil)
        try PocketServer.write(pid: 1234, to: file)
        #expect(PocketServer.readPid(from: file) == 1234)
        try FileManager.default.removeItem(at: file)
        #expect(PocketServer.readPid(from: file) == nil)
    }

    @Test func eachModelKeepsItsOwnPidFileSoOneLeftoverNeverHidesTheOther() {
        let home = FileManager.default.temporaryDirectory
        #expect(PocketServer.pidFile(model: "french", in: home) != PocketServer.pidFile(model: "english_18m_2026-10", in: home))
        #expect(PocketServer.pidFile(model: "french", in: home).lastPathComponent == "serve-french.pid")
    }

    @Test func thisProcessHasAPathAndAnImpossiblePidHasNone() {
        #expect(PocketServer.executablePath(of: getpid()) != nil)
        #expect(PocketServer.executablePath(of: 999_999) == nil)
    }

    @Test func anEngineThatIsntTheAppsKeepsItsRecordApart() {
        let app = URL(fileURLWithPath: "/Applications/Lair.app"), home = URL(fileURLWithPath: "/tmp/home")
        #expect(PocketServer.pidFolder(for: binary, app: app, home: home) == home)
        let demo = PocketServer.pidFolder(for: URL(fileURLWithPath: "/tmp/demo/pocket-tts"), app: app, home: home)
        let other = PocketServer.pidFolder(for: URL(fileURLWithPath: "/tmp/other/pocket-tts"), app: app, home: home)
        #expect(demo != home && other != home && demo != other)
    }

    @Test(.timeLimit(.minutes(1))) func startingAndStoppingADemoLeavesTheAppsRecordAlone() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = folder.appending(path: "pocket-tts")
        try Data("#!/bin/sh\nexec sleep 30\n".utf8).write(to: engine)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: engine.path)
        let app = URL(fileURLWithPath: "/nowhere/Lair.app"), home = folder.appending(path: "home", directoryHint: .isDirectory)
        let appRecord = PocketServer.pidFile(model: "english", in: home)
        try PocketServer.write(pid: 1234, to: appRecord)
        let demoRecord = PocketServer.pidFile(model: "english", in: PocketServer.pidFolder(for: engine, app: app, home: home))

        let server = PocketServer(model: "english", defaultVoice: "anna", timeout: .seconds(20), app: app,
                                  environment: ["LAIR_POCKET_TTS": engine.path], home: home)
        let starting = Task { try await server.ensureRunning() }
        while PocketServer.readPid(from: demoRecord) == nil, !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)) }
        #expect(PocketServer.readPid(from: demoRecord) != nil)
        #expect(PocketServer.readPid(from: appRecord) == 1234)
        // Until it's registered, stopping can't reach it: the start ends it instead.
        server.stop()
        _ = await starting.result
        #expect(PocketServer.readPid(from: demoRecord) == nil)
        #expect(PocketServer.readPid(from: appRecord) == 1234)
    }
}
