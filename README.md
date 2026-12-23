# Lair

A macOS menu-bar app to talk with your coding agents by voice. Speech-to-text and text-to-speech run on your Mac.

**[Website](https://areguig.github.io/lair/)**

## What it does

- **First launch:** a welcome window downloads the voices (with progress), asks for the microphone and lists the agents it found on your Mac.
- **English or French:** pick a language for each agent in Settings › Agents. A French agent speaks with a French voice (Estelle, Eve or Charles); English agents have 19 voices. Lair understands both. The app's screens are in English.
- **Talk:** hold <kbd>⌥ Space</kbd>, speak, let go. The agent answers out loud. Talking over it cuts it off.
- **Hang up from anywhere:** pick a shortcut in Settings › General; it ends the call in focus. Press it again to end the others. Calls can also hang up by themselves after a quiet spell (off by default).
- **Just reply:** after the agent answers, Lair listens for a few seconds (a ring empties on the talk button). Talk, and it sends once you pause for 1.5 seconds. Change the pause or turn it off in Settings › General.
- **The island:** Lair grows out of the notch when an agent talks or needs you, with its choices and OKs right there, and gets out of the way after. It never steals focus. While Lair speaks, it shows the sentence being said; in silent mode, the written answer.
- **The panel:** click Lair in the menu bar. Your agents sit in a sidebar with what each one is doing (speaking, needs your OK, at your keyboard), and the conversation beside it, with the model menu and the ⋯ menu in its header.
- **Agents in your terminal:** connect Claude Code or omp in Settings › On this Mac. Every session you start yourself can then speak to you and ask you out loud. Any other MCP agent can join too: Lair is a local MCP server with two tools, speak and ask.
- **Choices:** a question can come with choices, read out and shown as numbered buttons. Click one, press <kbd>⌘ 1</kbd>, or say "the blue one".
- **They come back by themselves:** when an agent's background work finishes, it tells you as soon as the call is free, then listens for your reply.
- **Several agents:** each call is a new session. Several can run at once; only the one in focus speaks, and the others tell you in one line when they're done or need you.
- **Switch agents:** start a sentence with an agent's name ("Iris, …") or click its name in the panel.
- **Pass it on:** "Nova, ask Claude what it thinks", or "ask Echo to do it" to the agent you're talking to. The other agent gets your words and the last exchange, answers out loud, and the first one hears its answer on its next turn.
- **Approvals:** when an agent asks before acting, answer by voice, in the panel or from the notification. The first answer wins. Lair never approves by itself; each agent's own approval mode (Claude's Accept edits, Copilot's Allow all…) is in Settings.
- **Model and thinking:** pick them from the model menu beside the agent's name, or say "switch to Opus", "think harder", "go fast", "go deep".
- **Continue at keyboard:** when a quick question turns into real work, the keyboard button opens the agent's own CLI on the same conversation (Claude, Codex and omp). Pressed during a turn, it goes there once the turn ends; press again to stay on voice. Lair stays quiet for it meanwhile; quit the CLI, or close its window, and the agent is back on voice, knowing what you did there. It opens in Terminal, iTerm2, Ghostty or herdr, chosen in Settings › General; in herdr, every agent at the keyboard shares one tab in a Lair space.
- **Show, don't say:** links and paths sit inside the agent's sentence, clickable, and are never read aloud.
- **Silent mode:** Lair writes instead of speaking. Switch it in the ⋯ menu or Settings, or say "go silent" and "speak again".
- **Answer length:** brief, normal or detailed for each agent, or say "be brief" or "more detail" during a call.
- **Sounds:** volume, and on or off for each kind, in Settings › General.
- **Light or dark, and accessible:** Lair follows your Mac's appearance, with Liquid Glass controls on macOS 26, and respects Reduce Motion, Reduce Transparency, Increase Contrast and VoiceOver.

## Agents

Lair talks to agents over the [Agent Client Protocol](https://agentclientprotocol.com) (ACP), one process per call. Pick a preset in Settings, give the command of any other ACP agent, or add one from the [ACP Registry](https://agentclientprotocol.com/registry) (Settings › + › More agents…). Registry agents stay on the version you added until you click **Update**.

| Preset | Runs | Needs |
|---|---|---|
| Claude | `npx @agentclientprotocol/claude-agent-acp` | [Node.js](https://nodejs.org), Claude Code signed in |
| Codex | `npx @agentclientprotocol/codex-acp` | [Node.js](https://nodejs.org), Codex signed in |
| Copilot | `copilot --acp` | [GitHub Copilot CLI](https://github.com/github/copilot-cli) |
| opencode | `opencode acp` | [opencode](https://opencode.ai) |
| omp | `omp acp` | [omp](https://github.com/can1357/oh-my-pi) |
| Hermes on this Mac | `hermes acp` | [Hermes Agent](https://github.com/NousResearch/hermes-agent) |
| Hermes (remote) | Hermes' OpenAI-compatible API server | Its address and API key |

omp leaves its own MCP servers out of a call unless you name them (omp 19.4.3 or later): `omp config set mcp.acpServers '["my-server"]'`, with the names from its `mcp.json`.

## Requirements

- macOS 15 or later on Apple Silicon
- Swift 6.4 (Xcode 27), only to build it yourself

The first launch downloads the speech models, once:

| Model | Size | When |
|---|---|---|
| Speech recognition (Parakeet v3, through [FluidAudio](https://github.com/FluidInference/FluidAudio)) | about 460 MB | First launch |
| English voice (Pocket TTS) | about 110 MB | First launch |
| French voice (Pocket TTS) | about 210 MB | The first time a French agent speaks |

## Install

Download `Lair-vX.Y.Z.dmg` from [Releases](https://github.com/areguig/lair/releases) and drag Lair to Applications. It's signed with a Developer ID and notarized by Apple, so it opens like any other app.

From 0.2.1 on, Lair updates itself: when a new version is out, an **Update** button shows in the panel. **Reset** and **Uninstall** are in Settings › General: files go to the Trash, saved secrets are deleted.

## Build

```sh
scripts/build-app.sh      # builds and installs ~/Applications/Lair.app
scripts/make-dmg.sh       # or wraps it in .build/Lair.dmg
open ~/Applications/Lair.app
```

The script signs the app with your Developer ID or Apple Development certificate if you have one, so the microphone permission survives rebuilds; `LAIR_SIGN_IDENTITY` picks another. With notary credentials saved by `xcrun notarytool store-credentials <profile>`, `LAIR_NOTARY_PROFILE=<profile> scripts/make-dmg.sh` also notarizes the disk image.

```sh
swift build
swift test
```

## Configure

Use **Settings…** in the panel, or edit `~/.config/lair/config.json`, which Lair writes with defaults on first launch:

```json
{
  "agents": [
    { "id": "claude", "name": "Claude", "kind": "claude-code", "voice": "fantine", "color": "#D97757",
      "model": "sonnet", "directory": "~/projects" },
    { "id": "iris", "name": "Iris", "kind": "claude-code", "language": "fr", "voice": "estelle", "color": "#4BA3E3" },
    { "id": "home", "name": "Home", "kind": "hermes", "voice": "jane", "color": "#7B5CFF",
      "url": "http://hermes.local:8642" }
  ]
}
```

| Field | Meaning |
|---|---|
| `language` | `en` or `fr`: the language the agent speaks and is understood in; unset means English |
| `voice` | A Pocket TTS voice for the agent's language: English such as `fantine` (the default), `alba`, `george` or `jane`; French `estelle` (the default), `eve` or `charles`. Settings lists them all. An unknown name, or one from the other language, uses the language's default |
| `model`, `thinking` | Starting model and thinking level; unset uses the agent's own default |
| `answers` | `brief`, `normal` or `detailed`: how much the agent says out loud; unset means normal |
| `registry` | The ACP Registry agent this one was added from; Lair keeps it on that version until you update |
| `env` | Environment variables for an ACP agent's command, over your shell's |
| `directory` | Working folder for Claude Code and omp sessions |
| `permissionMode` | Claude Code's `--permission-mode`; unset keeps your Claude Code settings |
| `url`, `headers` | Hermes: API address, and names of extra headers such as a proxy token |
| `disabled` | `true` turns the agent off: it keeps its settings but leaves the panel (the **On** switch in Settings) |

At the top level, `"listenForAnswers": false` stops Lair listening for your reply after each answer. `"pauseBeforeSending"` is the silence that ends your reply: `short` (0.8 s), `normal` (1.5 s, the default) or `long` (2.5 s). `"hangUpAfterMinutes": 15` hangs up a call after that many minutes with nothing going on. `"silent": true` makes Lair write instead of speak. `"sounds": { "volume": 0.5, "off": ["listening"] }` sets the volume (0 to 1) and switches off kinds: `listening`, `done`, `needsYou`, `problems`. `"terminal"` is where Continue at keyboard opens: `terminal` (the default), `iterm`, `ghostty` or `herdr`.

Secrets (API keys, header values) live in the Keychain, never in the file. A soul, which is extra instructions for one Claude Code or omp agent, is a Markdown file at `~/.config/lair/souls/<id>.md`.

## Troubleshooting

- What happened: `log show --last 1h --predicate 'subsystem == "dev.lair.app"'`. This shows each call
  start, agent process start and exit, output an agent printed outside its protocol, every problem
  shown in the panel, and turn timings.
- Agent error output: `~/Library/Logs/Lair/<id>.log`

## Credits

- [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0) runs speech recognition and voice detection on the Neural Engine.
- [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA (CC-BY-4.0) for speech-to-text in English and French.
- [Pocket TTS](https://github.com/kyutai-labs/pocket-tts) by Kyutai (MIT) speaks for your agents; Lair ships its `pocket-tts` program.
- The [voices](https://huggingface.co/kyutai/tts-voices): the VCTK corpus voices (and alba) are CC BY 4.0 (University of Edinburgh for VCTK), Kyutai's own recordings and voice donations are CC0.
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (MIT) for the global shortcuts.

The models download on first launch; they're not part of this repository.

## License

[MIT](LICENSE)
