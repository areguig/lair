import AppKit
import LairCore

/// Going on with a call in the agent's own CLI, and back to voice when that CLI quits.
extension Room {
    /// Agents whose CLI picks up the sessions Lair starts.
    func canHandOff(_ call: Call) -> Bool {
        !call.guest && call.agent.kind == .acp && KeyboardHandoff.command(preset: call.agent.preset, sessionID: "") != nil
    }

    /// Terminal always is; herdr also needs its command on your PATH, since Lair drives it from there.
    func isInstalled(_ terminal: KeyboardHandoff.Terminal) -> Bool {
        guard terminal != .terminal else { return true }
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminal.bundleID) != nil else { return false }
        return terminal != .herdr || isInstalled(program: "herdr-app") != false
    }

    func atKeyboardHint(_ call: Call) -> String {
        "\(call.agent.name) is at your keyboard · quit its CLI to bring it back"
    }

    /// Goes to the keyboard between turns; during one, once it ends, unless you press again.
    func pressKeyboard(_ call: Call) {
        guard call.inCall else { return }
        if isBetweenTurns(call) { handOff(call) } else { call.keyboardNext.toggle() }
    }

    /// Listening for your reply counts: the agent is done.
    private func isBetweenTurns(_ call: Call) -> Bool {
        !call.awaitsYou && (call.state == .ready || answering?.callID == call.id)
    }

    /// The call became free: the hand-off you asked for during the turn.
    func handOffIfAsked(_ call: Call) {
        guard call.keyboardNext, call.state == .ready else { return }
        call.keyboardNext = false
        handOff(call)
    }

    /// Hangs up and opens the agent's CLI on the same session; Lair stays quiet for it meanwhile.
    private func handOff(_ call: Call) {
        guard let session = call.session else { return }
        Task {
            guard let id = await session.resumableID,
                  let command = KeyboardHandoff.command(preset: call.agent.preset, sessionID: id) else {
                return report(in: call, .init(role: .problem, text: "\(call.agent.name) can't go on at the keyboard."))
            }
            var terminal = keyboardTerminal
            if !isInstalled(terminal) {
                show(hint: "\(terminal.name) isn't installed, so it opens in Terminal.")
                terminal = .terminal
            }
            let folder = (call.agent.directoryURL ?? FileManager.default.homeDirectoryForCurrentUser).path
            let script = KeyboardHandoff.script(command: command, folder: folder, path: environment?["PATH"])
            // The CLI must not open the session while this call still holds it.
            hangUp(call)
            call.atKeyboard = id
            do {
                let file = try Self.write(script, for: call.id)
                let launch = terminal == .herdr
                    ? KeyboardHandoff.herdrLaunch(file, folder: folder,
                                                  list: Data(try await Self.run(KeyboardHandoff.herdrList, environment: environment).utf8))
                    : KeyboardHandoff.windowLaunch(file, in: terminal)
                _ = try await Self.run(launch, environment: environment)
                Self.log.notice("\(call.id, privacy: .public): went on at the keyboard in \(terminal.rawValue, privacy: .public)")
                await waitForTheCLI(of: call, id)
            } catch {
                reopen(call, id)
                report(in: call, .init(role: .problem, text: "Couldn't open the terminal: \(error.localizedDescription)"))
            }
        }
    }

    /// Waits for the CLI to start, then to end however it ends (quit, closed window or pane), and takes the call back.
    /// Watching the process, not a signal from the terminal: a closed pane kills the script before it could say so.
    private func waitForTheCLI(of call: Call, _ id: String) async {
        var started = false
        for _ in 0..<30 where !started {
            started = await Self.isRunning(sessionID: id)
            if !started { try? await Task.sleep(for: .seconds(1)) }
        }
        while started, call.atKeyboard == id, await Self.isRunning(sessionID: id) {
            try? await Task.sleep(for: .seconds(2))
        }
        // Brought back by hand meanwhile.
        guard call.atKeyboard == id else { return }
        if !started { report(in: call, .init(role: .problem, text: "\(call.agent.name)'s CLI didn't start, so it's back here.")) }
        reopen(call, id)
    }

    /// The call button while the agent is at the keyboard: only once its CLI is gone, or both would write the session.
    func takeBackByHand(_ call: Call) {
        guard let id = call.atKeyboard else { return }
        Task {
            if await Self.isRunning(sessionID: id) { return show(hint: "Quit \(call.agent.name) in the terminal first.") }
            if call.atKeyboard == id { reopen(call, id) }
        }
    }

    private func reopen(_ call: Call, _ id: String) {
        call.atKeyboard = nil
        summon(call, reopening: id)
        if call.inCall { call.lines.append(.init(role: .info, text: "Back from the keyboard")) }
    }

    /// The script lives with Lair's other files, one per agent, replaced at each hand-off.
    private static func write(_ script: String, for agentID: String) throws -> URL {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Lair/Keyboard")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "\(agentID).command")
        try script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    /// Runs `command` and returns what it printed; failing, it throws what it said.
    private static func run(_ command: [String], environment: [String: String]?) async throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: command[0])
        process.arguments = Array(command.dropFirst())
        if let environment { process.environment = environment }
        let result = try await ProcessRun.run(process, includingErrors: true)
        guard result.status == 0 else {
            throw AgentFailure(message: result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result.output
    }

    /// Whether a CLI still runs with this session on its command line.
    private static func isRunning(sessionID: String) async -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/pgrep")
        process.arguments = ["-f", "--", sessionID]
        return (try? await ProcessRun.run(process))?.status == 0
    }
}
