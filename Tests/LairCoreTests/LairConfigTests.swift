import Foundation
import LairCore
import Testing

struct LairConfigTests {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "lair-\(UUID().uuidString)/config.json")
    }

    @Test func writesTheInitialConfigWhenMissing() throws {
        let url = temporaryURL()
        #expect(!LairConfig.exists(at: url))
        #expect(try LairConfig.load(from: url) == .initial)
        #expect(LairConfig.exists(at: url))
        #expect(try LairConfig.load(from: url) == .initial)
    }

    @Test func aFirstLaunchHasNoAgentsYet() {
        #expect(LairConfig.initial.agents.isEmpty)
    }

    @Test func readsAgentsWithOptionalFields() throws {
        let url = temporaryURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(##"{"agents":[{"id":"c","name":"C","kind":"claude-code","voice":"am_adam","color":"#000000"}]}"##.utf8)
            .write(to: url)
        let agent = try #require(try LairConfig.load(from: url).agents.first)
        #expect(agent.voice == "am_adam")
        #expect(agent.model == nil)
        #expect(agent.directoryURL == nil)
    }

    @Test func theKeyboardOpensInTerminalUnlessHerdrIsChosen() throws {
        let url = temporaryURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"agents":[]}"#.utf8).write(to: url)
        #expect(try LairConfig.load(from: url).keyboardTerminal == .terminal)
        try Data(#"{"agents":[],"terminal":"herdr"}"#.utf8).write(to: url)
        #expect(try LairConfig.load(from: url).keyboardTerminal == .herdr)
    }

    @Test func listensAndShowsTheIslandUnlessTurnedOff() {
        var config = LairConfig.initial
        #expect(config.listensForAnswers && config.showsIsland)
        config.listenForAnswers = false
        config.island = false
        #expect(!config.listensForAnswers && !config.showsIsland)
    }

    @Test func agentsShowThingsUnlessTurnedOffOrThereIsNoIsland() {
        var config = LairConfig(agents: [])
        #expect(config.agentsCanShowThings)
        config.island = false
        #expect(!config.agentsCanShowThings)
        config.island = nil
        config.agentsShowThings = false
        #expect(!config.agentsCanShowThings)
    }

    @Test(arguments: [
        (nil, "0.8.0", false), (nil, "0.8.0-rc.1", true), (nil, nil, false),
        (true, "0.8.0", true), (false, "0.8.0-rc.1", false),
    ] as [(Bool?, String?, Bool)])
    func releaseCandidatesAreForThoseWhoAskedOrRunOne(chosen: Bool?, version: String?, takes: Bool) {
        var config = LairConfig(agents: [])
        config.releaseCandidates = chosen
        #expect(config.takesReleaseCandidates(running: version) == takes)
    }

    @Test func pausesNormallyBeforeSendingUnlessToldOtherwise() throws {
        let url = temporaryURL()
        try LairConfig.initial.save(to: url)
        #expect(try LairConfig.load(from: url).sendingPause == .normal)
        var config = LairConfig.initial
        config.pauseBeforeSending = .long
        try config.save(to: url)
        #expect(try String(contentsOf: url, encoding: .utf8).contains(#""pauseBeforeSending" : "long""#))
        #expect(try LairConfig.load(from: url).sendingPause == .long)
    }

    @Test func callsStayOpenUnlessGivenAQuietSpell() throws {
        let url = temporaryURL()
        try LairConfig.initial.save(to: url)
        #expect(try LairConfig.load(from: url).hangUpAfterMinutes == nil)
        try Data(#"{"agents":[],"hangUpAfterMinutes":15}"#.utf8).write(to: url)
        #expect(try LairConfig.load(from: url).quietMinutes == 15)
        var config = LairConfig.initial
        for never in [nil, 0, -5] {
            config.hangUpAfterMinutes = never
            #expect(config.quietMinutes == nil)
        }
    }

    @Test func eachPauseLastsAsLongAsSettingsSays() {
        #expect(SendingPause.allCases.map(\.seconds) == [0.8, 1.5, 2.5])
    }

    /// Configs from before ACP: their Claude Code and omp agents become those presets, keeping their settings.
    @Test func readsClaudeCodeAndOmpAgentsAsTheirPresets() throws {
        let url = temporaryURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(##"{"agents":[{"id":"c","name":"C","kind":"claude-code","voice":"v","color":"#000000","model":"opus","permissionMode":"plan"},{"id":"o","name":"O","kind":"omp","voice":"v","color":"#000000","thinking":"high"}]}"##.utf8)
            .write(to: url)
        let agents = try LairConfig.load(from: url).agents
        #expect(agents.map(\.kind) == [.acp, .acp])
        #expect(agents.map(\.preset) == ["claude", "omp"])
        #expect(agents.map(\.launchCommand) == [AgentPreset.claude.command, ["omp", "acp"]])
        #expect(agents[0].model == "opus")
        #expect(agents[1].thinking == "high")
    }

    @Test func keepsTheAgentsOtherChoices() throws {
        let url = temporaryURL()
        var agent = AgentConfig(id: "c", name: "C", preset: .claude, voice: "v", color: "#000000")
        agent.options = ["mode": "acceptEdits"]
        try LairConfig(agents: [agent]).save(to: url)
        #expect(try LairConfig.load(from: url).agents.first?.options == ["mode": "acceptEdits"])
    }

    @Test func anAgentsOwnCommandWinsOverItsPreset() {
        var agent = AgentConfig(id: "a", name: "A", kind: .acp, voice: "v", color: "#000000")
        #expect(agent.launchCommand == nil)
        agent.command = ["my-agent", "--acp"]
        #expect(agent.launchCommand == ["my-agent", "--acp"])
    }

    @Test func aPresetIsInstalledWhenItsProgramIsOnThePath() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "lair-path-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!AgentPreset.omp.isInstalled(path: "/nowhere:\(folder.path)"))
        let program = folder.appending(path: "omp")
        FileManager.default.createFile(atPath: program.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        #expect(AgentPreset.omp.isInstalled(path: "/nowhere:\(folder.path)"))
    }

    @Test func keepsHeaderNamesInTheConfigAndValuesInTheKeychain() throws {
        let url = temporaryURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(##"{"agents":[{"id":"h","name":"H","kind":"hermes","voice":"v","color":"#000000","headers":["X-Token"]}]}"##.utf8)
            .write(to: url)
        let agent = try #require(try LairConfig.load(from: url).agents.first)
        #expect(agent.headers == ["X-Token"])
        #expect(agent.secretAccounts == ["api-key", "header:X-Token"])
    }

    @Test func expandsTildeInTheDirectory() {
        let agent = AgentConfig(id: "c", name: "C", preset: .claude, voice: "v", color: "#000000", directory: "~/dev")
        #expect(agent.directoryURL?.path == FileManager.default.homeDirectoryForCurrentUser.appending(path: "dev").path)
    }

    @Test func anOldConfigAnswersNormallyAndIsWrittenBackUnchanged() throws {
        let url = temporaryURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(##"{"agents":[{"id":"c","name":"C","kind":"acp","voice":"am_adam","color":"#000000"}]}"##.utf8).write(to: url)
        let config = try LairConfig.load(from: url)
        #expect(config.agents[0].answers == nil)
        try config.save(to: url)
        #expect(!(try String(contentsOf: url, encoding: .utf8)).contains("answers"))
    }

    @Test func aRoleIsOptionalAndSurvivesASaveAndLoad() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var agent = AgentConfig(id: "a", name: "Nova", preset: .claude, voice: "anna", color: "#000000")
        try LairConfig(agents: [agent]).save(to: url)
        #expect(try LairConfig.load(from: url).agents[0].role == nil)
        #expect(!(try String(contentsOf: url, encoding: .utf8)).contains("role"))
        agent.role = "Security"
        try LairConfig(agents: [agent]).save(to: url)
        #expect(try LairConfig.load(from: url).agents[0].role == "Security")
    }

    @Test(arguments: AgentConfig.Answers.allCases)
    func answersSurviveASaveAndLoad(_ answers: AgentConfig.Answers) throws {
        let url = temporaryURL()
        var agent = AgentConfig(id: "c", name: "C", kind: .acp, voice: "am_adam", color: "#000000")
        agent.answers = answers
        try LairConfig(agents: [agent]).save(to: url)
        #expect(try LairConfig.load(from: url).agents[0].answers == answers)
    }

    @Test func approvalsAskUnlessYouChoseOtherwise() throws {
        let old = ##"{"id":"a","name":"A","kind":"acp","voice":"anna","color":"#000000"}"##
        var agent = try JSONDecoder().decode(AgentConfig.self, from: Data(old.utf8))
        #expect(agent.approvals == nil)
        agent.approvals = .everything
        #expect(try JSONDecoder().decode(AgentConfig.self, from: JSONEncoder().encode(agent)).approvals == .everything)
    }

    @Test func anOldConfigSpeaksEnglishAndIsWrittenBackWithoutALanguage() throws {
        let url = temporaryURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(##"{"agents":[{"id":"c","name":"C","kind":"acp","voice":"fantine","color":"#000000"}]}"##.utf8).write(to: url)
        let config = try LairConfig.load(from: url)
        #expect(config.agents[0].language == nil)
        #expect(config.agents[0].spokenLanguage == .english)
        try config.save(to: url)
        #expect(!(try String(contentsOf: url, encoding: .utf8)).contains("language"))
    }

    @Test func aFrenchAgentIsSavedAsFrAndReadBack() throws {
        let url = temporaryURL()
        var agent = AgentConfig(id: "c", name: "C", kind: .acp, voice: "estelle", color: "#000000")
        agent.language = .french
        try LairConfig(agents: [agent]).save(to: url)
        #expect(try String(contentsOf: url, encoding: .utf8).contains(#""language" : "fr""#))
        #expect(try LairConfig.load(from: url).agents[0].spokenLanguage == .french)
    }

    @Test func switchingLanguageKeepsAVoiceBothHaveAndOtherwiseTakesTheDefault() {
        var agent = AgentConfig(id: "c", name: "C", kind: .acp, voice: "eve", color: "#000000")
        agent.speak(.french)
        #expect(agent.language == .french && agent.voice == "eve")
        agent.voice = "estelle"
        agent.speak(.english)
        #expect(agent.language == nil && agent.voice == "fantine")
        agent.voice = "george"
        agent.speak(.french)
        #expect(agent.voice == "estelle")
    }
}

struct AgentRegistryFieldsTests {
    @Test func aPresetAgentRunsItsPresetsRegistryEntryUnlessAddedFromAnother() {
        var codex = AgentConfig(id: "c", name: "Codex", preset: .codex, voice: "v", color: "#000000")
        #expect(codex.registryEntry == "codex-acp")
        codex.registry = "other"
        #expect(codex.registryEntry == "other")
        let omp = AgentConfig(id: "o", name: "omp", preset: .omp, voice: "v", color: "#000000")
        #expect(omp.registryEntry == nil)
    }

    @Test func unsetFieldsAreNotWrittenAndOldConfigsReadUnchanged() throws {
        let old = Data(##"{"agents":[{"id":"c","name":"C","kind":"acp","voice":"v","color":"#000000"}]}"##.utf8)
        let config = try JSONDecoder().decode(LairConfig.self, from: old)
        #expect(config.agents[0].env == nil && config.agents[0].registry == nil)
        let written = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        #expect(!written.contains("env") && !written.contains("registry"))
    }

    @Test func envAndRegistrySurviveASaveAndLoad() throws {
        var agent = AgentConfig(id: "c", name: "C", kind: .acp, voice: "v", color: "#000000")
        agent.env = ["A": "1"]
        agent.registry = "auggie"
        let data = try JSONEncoder().encode(LairConfig(agents: [agent]))
        #expect(try JSONDecoder().decode(LairConfig.self, from: data).agents[0] == agent)
    }

    @Test func theAgentsEnvironmentGoesOverTheShells() {
        var agent = AgentConfig(id: "c", name: "C", kind: .acp, voice: "v", color: "#000000")
        #expect(agent.launchEnvironment(over: ["PATH": "/bin"]) == ["PATH": "/bin"])
        #expect(agent.launchEnvironment(over: nil) == nil)
        agent.env = ["PATH": "/mine", "X": "1"]
        #expect(agent.launchEnvironment(over: ["PATH": "/bin", "HOME": "/h"]) == ["PATH": "/mine", "X": "1", "HOME": "/h"])
        #expect(agent.launchEnvironment(over: nil) == ["PATH": "/mine", "X": "1"])
    }
}

struct LairConfigSavingTests {
    @Test func savesAndReadsBackTheSameConfig() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "lair-\(UUID().uuidString)/config.json")
        var config = LairConfig(agents: [AgentConfig(id: "claude", name: "Claude", preset: .claude, voice: "af_heart", color: "#D97757")])
        config.agents.append(AgentConfig(id: "echo", name: "Echo", kind: .hermes, voice: "bf_emma", color: "#7B5CFF",
                                         url: "http://hermes.local:8642"))
        try config.save(to: url)
        #expect(try LairConfig.load(from: url) == config)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("\"url\" : \"http://hermes.local:8642\""))
        #expect(!text.contains("permissionMode"))
    }

    @Test func givesNewAgentsUniqueReadableIDs() {
        let config = LairConfig(agents: [AgentConfig(id: "claude", name: "Claude", preset: .claude, voice: "af_heart", color: "#D97757")])
        #expect(config.newAgentID(for: "Claude") == "claude2")
        #expect(config.newAgentID(for: "My Agent!") == "myagent")
        #expect(config.newAgentID(for: "Écho") == "cho")
        #expect(config.newAgentID(for: "") == "agent")
    }
}

struct NewAgentTests {
    private let voices = ["fantine", "george", "jane"]

    @Test func firstAgentKeepsItsLabelAndTakesTheFirstVoiceAndColor() {
        let agent = LairConfig.initial.newAgent(named: "Claude", voices: voices)
        #expect(agent.name == "Claude")
        #expect(agent.id == "claude")
        #expect(agent.kind == .acp)
        #expect(agent.voice == "fantine")
        #expect(agent.color == AgentConfig.palette[0])
    }

    @Test func namesAndIDsStayUniqueEvenWhenCaseDiffers() {
        var config = LairConfig.initial
        config.agents.append(config.newAgent(named: "Claude", voices: voices))
        config.agents.append(config.newAgent(named: "claude", voices: voices))
        config.agents.append(config.newAgent(named: "Claude", voices: voices))
        #expect(config.agents.map(\.name) == ["Claude", "claude 2", "Claude 3"])
        #expect(Set(config.agents.map(\.id)).count == 3)
    }

    @Test func eachAgentGetsTheFirstVoiceNobodyUses() {
        var config = LairConfig.initial
        for _ in 0..<2 { config.agents.append(config.newAgent(named: "Codex", voices: voices)) }
        #expect(config.agents.map(\.voice) == ["fantine", "george"])
        config.agents.removeFirst()
        #expect(config.newAgent(named: "Codex", voices: voices).voice == "fantine")
    }

    @Test func fallsBackToTheDefaultVoiceWhenAllAreUsed() {
        var config = LairConfig.initial
        config.agents.append(config.newAgent(named: "A", voices: ["x"]))
        #expect(config.newAgent(named: "B", voices: ["x"]).voice == "fantine")
    }

    @Test func colorsCycleThroughThePalette() {
        var config = LairConfig.initial
        for i in 0...AgentConfig.palette.count {
            let agent = config.newAgent(named: "Agent", voices: voices)
            #expect(agent.color == AgentConfig.palette[i % AgentConfig.palette.count])
            config.agents.append(agent)
        }
    }
}

struct KeychainTests {
    @Test func storesReplacesAndRemovesASecret() throws {
        let service = "lair.test-\(UUID().uuidString)"
        defer { Keychain.delete(service: service, account: "api-key") }
        try Keychain.setPassword("first", service: service, account: "api-key")
        try Keychain.setPassword("second", service: service, account: "api-key")
        #expect(Keychain.password(service: service, account: "api-key") == "second")
        try Keychain.setPassword("", service: service, account: "api-key")
        #expect(Keychain.password(service: service, account: "api-key") == nil)
    }
}

struct DisabledAgentTests {
    private func config(_ agents: String) throws -> LairConfig {
        try JSONDecoder().decode(LairConfig.self, from: Data(#"{"agents":[\#(agents)]}"#.utf8))
    }

    @Test func turnedOffAgentsStayInTheFileButOutOfTheRoom() throws {
        let config = try config(#"{"id":"a","name":"A","kind":"omp","voice":"af_heart","color":"red"},"#
            + #"{"id":"b","name":"B","kind":"omp","voice":"af_heart","color":"red","disabled":true}"#)
        #expect(config.agents.map(\.id) == ["a", "b"])
        #expect(config.enabledAgents.map(\.id) == ["a"])
    }

    @Test func anAgentIsOnUnlessTurnedOff() throws {
        let config = try config(#"{"id":"a","name":"A","kind":"omp","voice":"af_heart","color":"red"}"#)
        #expect(config.agents[0].disabled == nil)
        #expect(config.enabledAgents.count == 1)
    }
}
