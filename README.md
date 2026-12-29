<div align="center">

<img src="site/img/icon-256.png" width="96" alt="">

# Lair

**Your coding agents, out loud.**

Talk to Claude, Codex, Copilot and any other ACP agent by voice, from your Mac's menu bar.<br>
Free and open source. All speech runs on your Mac.

[Website](https://lair.hacklee.dev/) · [Download](https://github.com/areguig/lair/releases/latest) · [What you can say](docs/voice.md) · [Configuration](docs/configuration.md)

</div>

<p align="center">
  <a href="https://lair.hacklee.dev/#demo"><img src="site/img/demo-loop.webp" width="100%" alt="You ask Atlas if photo sharing is ready; it asks Iris, the security agent, and tells you what she found"></a><br>
  <a href="https://lair.hacklee.dev/#demo">Watch the full demo, with sound</a>
</p>

<p align="center">
  <img src="site/img/reply-dark.jpg" width="32%" alt="Lair's panel: an agent has answered out loud and Lair is listening for the reply">
  <img src="site/img/approval-dark.jpg" width="32%" alt="An agent needs your OK to run a command, with Deny, Always allow and Allow buttons">
  <img src="site/img/keyboard-dark.jpg" width="32%" alt="The same conversation, continued at the keyboard in the agent's own CLI">
</p>

## Install

```sh
brew install --cask areguig/tap/lair
```

Or download the disk image from [Releases](https://github.com/areguig/lair/releases/latest) and drag Lair to Applications. It's signed and notarized by Apple.

You need macOS 15 or later on Apple Silicon, and at least one of the [agents below](#agents). On first launch, Lair downloads its voice models (about 730 MB, once), asks for the microphone and finds the agents on your Mac.

Then hold <kbd>⌥ Space</kbd>, speak, and let go. The agent answers out loud.

Lair updates itself: when a new version is out, **Install Lair …** appears in the panel's ⋯ menu.

**Try new versions early:** turn on **Get release candidates** at the bottom of Settings › General. They can have bugs, so [tell us](https://github.com/areguig/lair/issues) what you find. Turn it off and you stay on your version until the next full release.

## What you can do

**Talk**
- **Just reply.** After an answer, Lair listens for a few seconds and sends when you pause. Talk over an answer to cut it off.
- **Run several agents.** The one in focus speaks; the others tell you in one line when they're done or need you. Start with a name to switch: "Iris, …". Give each one a role, such as Security, to tell them apart.
- **Pass it on.** "Nova, ask Claude what it thinks." Nova asks Claude and tells you the answer.
- **Steer by voice.** "Switch to Opus", "think harder", "be brief", "go silent".
- **See what's better seen.** The agent can open a box under the notch with a comparison, code, a picture, options to pick from, or a field to type a name it can't hear right. Click, type or just say it; "close it" closes the box.

<p align="center">
  <img src="site/img/box.webp" width="60%" alt="A box under the notch: an agent compares three options in a table, shows the change in code, and offers three choices to click">
</p>

**Stay in control**
- **Approve your way.** By voice, in the panel, from the notch or a notification. Say yes once, to all until the turn ends, or always. Nothing is approved unless you said so.
- **Get news when it's ready.** When background work finishes, the agent tells you as soon as you're free.
- **Continue at the keyboard.** One button opens the agent's own CLI on the same conversation (Claude, Codex and omp), in Terminal, iTerm2, Ghostty or herdr. Quit the CLI and you're back on voice; the agent knows what you did there.

**Give your terminal sessions a voice**
- Connect Claude Code or omp in Settings › On this Mac. The sessions you start yourself can then speak to you and ask you questions, which you answer by voice or with a click.
- Any other MCP agent can join: Lair is a local MCP server with two tools, `speak` and `ask`.

**Make it yours**
- English or French for each agent, with its own voice, answer length and personality. The app's screens are in English.
- Silent mode, sounds and shortcuts.
- Calls that hang up after a quiet spell, and go on where you left off when you talk again (with agents that can resume a session, like Claude, opencode and omp).
- Light and dark, VoiceOver, Reduce Motion and Increase Contrast.

## Agents

Lair speaks the [Agent Client Protocol](https://agentclientprotocol.com) (ACP). Pick a preset in Settings, add an agent from the [ACP Registry](https://agentclientprotocol.com/registry) (**+** › **More agents…**), or give any ACP agent's command.

| Preset | Runs | Needs |
|---|---|---|
| Claude | `npx @agentclientprotocol/claude-agent-acp` | [Node.js](https://nodejs.org), Claude Code signed in |
| Codex | `npx @agentclientprotocol/codex-acp` | [Node.js](https://nodejs.org), Codex signed in |
| Copilot | `copilot --acp` | [GitHub Copilot CLI](https://github.com/github/copilot-cli) |
| opencode | `opencode acp` | [opencode](https://opencode.ai) |
| omp | `omp acp` | [omp](https://github.com/can1357/oh-my-pi) |
| Hermes on this Mac | `hermes acp` | [Hermes Agent](https://github.com/NousResearch/hermes-agent) |
| Hermes (remote) | Hermes' OpenAI-compatible API server | Its address and API key |

Registry agents stay on the version you added until you click **Update**.

<details>
<summary>Using your omp MCP servers in a call</summary>

omp leaves its own MCP servers out of a call unless you name them (omp 19.4.3 or later): `omp config set mcp.acpServers '["my-server"]'`, with the names from its `mcp.json`.

</details>

## Privacy

Speech recognition and voices run on your Mac, so your audio never leaves it. Your words reach the agent as text, as if you had typed them, and the agent sends them to its own model as usual. Secrets such as API keys stay in the Keychain.

**Reset** and **Uninstall** are in Settings › General: files go to the Trash, saved secrets are deleted.

## Configure

Everything is in **Settings…**, in the panel's ⋯ menu. To edit the file by hand, see [Configuration](docs/configuration.md).

## Troubleshooting

- **What happened:** calls, agent processes, problems and timings are in the system log.
  ```sh
  /usr/bin/log show --last 1h --info --predicate 'subsystem == "dev.lair.app"'
  ```
- **What an agent printed as errors:** `~/Library/Logs/Lair/<id>.log`

Still stuck? [Open an issue](https://github.com/areguig/lair/issues).

## Build from source

You need Swift 6.4 (Xcode 27).

```sh
swift test
scripts/build-app.sh      # builds and installs ~/Applications/Lair.app
scripts/make-dmg.sh       # or wraps it in .build/Lair.dmg
```

The script signs the app with your Developer ID or Apple Development certificate if you have one, so the microphone permission survives rebuilds; `LAIR_SIGN_IDENTITY` picks another. With notary credentials saved by `xcrun notarytool store-credentials <profile>`, `LAIR_NOTARY_PROFILE=<profile> scripts/make-dmg.sh` also notarizes the disk image.

## Credits

- [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0) runs speech recognition and voice detection on the Neural Engine.
- [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) by Moondream (CC-BY-4.0), trained further from NVIDIA's [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) (CC-BY-4.0), for speech-to-text in English and French.
- [Pocket TTS](https://github.com/kyutai-labs/pocket-tts) by Kyutai (MIT) speaks for your agents; Lair ships its `pocket-tts` program.
- The [voices](https://huggingface.co/kyutai/tts-voices): the VCTK corpus voices (and alba) are CC BY 4.0 (University of Edinburgh for VCTK), Kyutai's own recordings and voice donations are CC0.
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (MIT) for the global shortcuts.

The models download on first launch; they're not part of this repository.

## License

[MIT](LICENSE)
