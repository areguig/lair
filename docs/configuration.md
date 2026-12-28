# Configuration

Lair keeps its settings in `~/.config/lair/config.json`. **Settings…** in the panel's ⋯ menu edits the same file, so you only need this page to change it by hand.

```json
{
  "agents": [
    { "id": "claude", "name": "Claude", "kind": "acp", "preset": "claude", "voice": "fantine",
      "color": "#D97757", "model": "sonnet", "directory": "~/projects" },
    { "id": "iris", "name": "Iris", "kind": "acp", "preset": "codex", "language": "fr",
      "voice": "estelle", "color": "#4BA3E3" },
    { "id": "home", "name": "Home", "kind": "hermes", "voice": "jane", "color": "#7B5CFF",
      "url": "http://hermes.local:8642" }
  ],
  "pauseBeforeSending": "normal",
  "hangUpAfterMinutes": 15
}
```

## Agents

`id`, `name`, `kind`, `voice` and `color` are required.

| Field | Meaning |
|---|---|
| `kind` | `acp` for an agent on this Mac, `hermes` for a remote Hermes |
| `preset` | `claude`, `codex`, `copilot`, `opencode`, `omp` or `hermes` |
| `command` | The command of an ACP agent that isn't a preset, such as `["my-agent", "--acp"]` |
| `role` | What the agent is for, in a word or two, such as `Security`: shown under its name, and known to the agents that can ask it. They learn a change on their next call |
| `color` | The agent's color, as `#RRGGBB` |
| `language` | `en` or `fr`: the language the agent speaks and is understood in; unset means English |
| `voice` | A Pocket TTS voice for the agent's language: English such as `fantine` (the default), `alba`, `george` or `jane`; French `estelle` (the default), `eve` or `charles`. Settings lists them all. An unknown name, or one from the other language, uses the language's default |
| `model`, `thinking` | Starting model and thinking level; unset uses the agent's own default |
| `options` | The agent's other choices when a call starts, by the ids it gives them, such as `{"mode": "acceptEdits"}` for Claude |
| `answers` | `brief`, `normal` or `detailed`: how much the agent says out loud; unset means normal |
| `approvals` | `everything` allows all it asks for without asking you; unset means it asks |
| `askable` | `false` keeps other agents from asking it questions |
| `directory` | The agent's working folder; unset means your home folder |
| `env` | Environment variables for an ACP agent's command, over your shell's |
| `registry` | The ACP Registry agent this one was added from; Lair keeps it on that version until you update |
| `url`, `headers` | Hermes: API address, and names of extra headers such as a proxy token |
| `disabled` | `true` turns the agent off: it keeps its settings but leaves the panel (the **On** switch in Settings) |

## The app

These sit at the top level, beside `agents`. All are optional.

| Field | Meaning |
|---|---|
| `listenForAnswers` | `false` stops Lair listening for your reply after each answer |
| `agentsAskEachOther` | `false` keeps agents from asking each other, even when you tell them to |
| `agentsShowThings` | `false` keeps agents from opening the box under the notch; hiding Lair there (`island`) does too |
| `pauseBeforeSending` | The silence that ends your reply: `short` (0.8 s), `normal` (1.5 s, the default) or `long` (2.5 s) |
| `hangUpAfterMinutes` | Hangs up a call after this many minutes with nothing going on; unset means never. Talk to the agent again and the conversation goes on, unless you hang up yourself or quit Lair |
| `island` | `false` hides Lair from the top of the screen |
| `silent` | `true` makes Lair write instead of speak |
| `sounds` | Volume from 0 to 1, and the kinds to switch off (`listening`, `done`, `needsYou`, `problems`): `{ "volume": 0.5, "off": ["listening"] }` |
| `terminal` | Where Continue at keyboard opens: `terminal` (the default), `iterm`, `ghostty` or `herdr` |
| `releaseCandidates` | `true` offers release candidates as updates, `false` never does; unset means only while you run one |

## Souls

A soul is extra instructions for one agent: who it is and how it talks. Write it in Settings, or as a Markdown file at `~/.config/lair/souls/<id>.md`. Remote Hermes agents keep their own.

## Secrets

API keys and header values live in the Keychain, never in the file.
