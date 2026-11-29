# Crews Next

Crews Next is a local desktop workbench for AI coding agents. It gives
Claude Code, Codex, Gemini CLI, Ollama/local models, and custom command-line
clients one shared window with tabs, session lists, work logs, artifacts, a
terminal, context meters, and handoff tools.

This is a security-sensitive developer tool. It can touch local files, launch
agent CLIs, run terminal commands through those agents, store chat history, and
read local model output. Treat it like an IDE with automation powers.

## Current Status

Crews has two local desktop shells during the native transition:

- **Crews Next** (`crews-next`) is the existing
  Tauri/Svelte interface.
- **Crews** (`crews`) is the Flutter native
  shell. It is installed side-by-side and uses the same local Python bridge and
  session data.

The Python bridge process is the local backend that talks to installed agent
CLIs.

Important current behavior:

- Conversation shows user-facing chat only. Tool output, commands, reasoning,
  and process details belong in Work Log.
- Agent status replies are instructed to use **Needed**, **Done**, and **Left**
  sections instead of long process paragraphs.
- Context meters exist for Claude, Codex, Gemini, and local sessions when
  context data is available. Claude and Codex account-limit windows are shown
  when their CLIs expose telemetry; Gemini and Ollama currently report that no
  account-limit telemetry is available.
- In Crews, the account-limit chip uses short labels such as
  `5h maxed · week 45%`; selecting it opens the detailed provider view.
- Session list warning dots mean context usage only: orange at handoff-ready
  context (70%+), red when the displayed context reaches 100%.
- Single-session delete in Crews is confirmed inline on the
  row with x/check controls, matching the compact old-app flow.
- Crews opens maximized by default. On Wayland, exact window
  placement (which output, which position) is owned by the desktop/compositor
  rather than saved or restored by Crews itself.

## Project-First Workflow

In Crews, a project is a real folder on disk, not a group of
chat sessions. Open **Projects** to browse registered folders. Selecting a row
opens that folder's file tree without creating or switching chats. Use the
row's **New chat** action only when you want a new agent session rooted in that
project.

Registering a folder creates `.crews/project.json` inside it and adds
the folder to Crews's local project index. Crews keeps its existing global session
store for compatibility, and also writes private project-local records for
registered projects:

| Project-relative path | Purpose |
| --- | --- |
| `.crews/project.json` | Stable project identity and registry metadata |
| `.crews/chats/` | Mirrored Crews session JSON and native Claude/Codex/Gemini transcripts |
| `.crews/handoffs/` | Mirrored continuation handoff packets |

The chat and handoff directories are added to
`.crews/.gitignore`, and Crews writes their directories/files with
user-only permissions. Agent sessions created from the project use the project
folder as their working directory. Terminal-native sessions are associated by
that same canonical working directory when native history is synchronized, so
Crews and Claude Code or Codex launched from Konsole see the same source tree.
Manual edits remain ordinary project files and appear on the next file-tree
refresh.

## Quick Start

From this repository:

```bash
bash install.sh
crews-next
```

`bash install.sh` is the supported install command. It builds the frontend and
native Tauri binary, installs the runtime files, installs the user systemd
service, restarts the backend bridge, and bumps the source version for the next
build.

Do not restart or reinstall while an agent turn is actively running. Restarting
the backend can interrupt an in-flight Claude, Codex, or Gemini process.

To install the native Flutter shell side-by-side:

```bash
./install-native.sh
crews
```

## Requirements

### System Build Dependencies

Debian / Ubuntu:

```bash
sudo apt install -y \
  build-essential pkg-config \
  libwebkit2gtk-4.1-dev libssl-dev \
  libgtk-3-dev libayatana-appindicator3-dev librsvg2-dev
```

Fedora / RHEL:

```bash
sudo dnf install -y \
  gcc pkg-config openssl-devel \
  webkit2gtk4.1-devel gtk3-devel \
  librsvg2-devel libappindicator-gtk3-devel
```

### Required Build Tools

| Tool | Notes |
| --- | --- |
| `node` | Node.js 18 or later |
| `pnpm` | Installed globally or available on `PATH` |
| `cargo` | Stable Rust toolchain |
| `python3` | Python 3.10 or later |
| `pkg-config` | Used to find WebKitGTK |

### Optional Agent CLIs

Crews Next ships no API keys, tokens, or bundled accounts. Install and
authenticate only the clients you want to use:

| Agent | Install / sign-in |
| --- | --- |
| Claude Code | `npm install -g @anthropic-ai/claude-code`, then `claude login` |
| Codex | `npm install -g @openai/codex`, then sign in through the CLI |
| Gemini CLI | `npm install -g @google/gemini-cli`, then `gemini auth login` |
| Ollama | Install from <https://ollama.com/download>, then `ollama pull <model>` |

## Run

After install:

```bash
crews-next
```

You can also launch **Crews Next** from the application menu.

After native install:

```bash
crews
```

You can also launch **Crews** from the application menu.

The launcher starts the local backend service if it is not already running. The
backend listens on `127.0.0.1:8765`.

## Validate A Checkout

Use the real commands from this repo:

```bash
python3 -m py_compile crews_server.py
python3 -m unittest discover -s tests
pnpm --dir ui-next check
pnpm --dir ui-next build
git diff --check
```

For a full local release build and install:

```bash
bash install.sh
```

For a side-by-side native release build and install:

```bash
./install-native.sh
```

## Development

Frontend dev server:

```bash
cd ui-next
pnpm install
pnpm dev
```

Tauri development window:

```bash
cd ui-next
pnpm tauri dev
```

Release build without installing:

```bash
cd ui-next
pnpm tauri build
```

## Runtime Layout

| Path | Purpose |
| --- | --- |
| `~/.local/bin/crews-next` | Launcher wrapper |
| `~/.local/share/crews-next/crews-next-bin` | Installed native desktop binary |
| `~/.local/share/crews-next/crews_server.py` | Installed Python backend bridge |
| `~/.config/systemd/user/crews-next-server.service` | User service for the backend bridge |
| `~/.config/crews-next/` | Local app data, sessions, config, logs, bridge token |
| `~/.config/crews-next/sessions/` | Session JSON files |
| `<project>/.crews/` | Project identity plus private chat/handoff mirrors for registered projects |
| `~/.config/crews-next/debug.jsonl` | Backend debug log |

## Data And Privacy

All Workbench data is local to your machine. The app itself does not provide
cloud sync or telemetry.

Sensitive local data can still pass through the installed agent CLIs you use.
For example, if you ask Claude, Codex, Gemini, or a local tool agent to read a
file, run a command, inspect a repo, or call a connector, that tool may access
the requested local data according to its own permissions and account state.

Protect these files and folders:

- `~/.config/crews-next/`
- project `.env` files
- API key files and credential stores
- native client config folders such as `~/.claude`, `~/.codex`, and `~/.gemini`

## More Documentation

- [Operations guide](docs/OPERATIONS.md)
- [Manual smoke-test checklist](docs/SMOKE_TEST.md)
- [Security model](docs/SECURITY_MODEL.md)
- [Frontend architecture](ui-next/ARCHITECTURE.md)
- [Parity audit](ui-next/PARITY-AUDIT.md)
- [Changelog](CHANGELOG.md)
