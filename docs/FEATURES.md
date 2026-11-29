# Everything Crews can do

A complete list of what's in the current beta. Anything not in this file, Crews does not
claim to do. Known gaps are at the bottom.

---

## The agents it drives

Crews runs CLIs installed on your machine.
Compatible with command-line AI assistants. Pick yours at setup and sign in with your own account.
Supported clients are detected automatically; custom clients are explicit
configuration. Optional saved-key and connector features store only values
the user deliberately enters.

| Client | Models | Notes |
|---|---|---|
| **Claude Code** | fable, opus, sonnet, haiku | Streaming, tool events, sub-agents, usage limits |
| **Codex** | whatever your installed Codex ships | Model list is read from the binary, so new models appear when you update Codex |
| **Antigravity** | Auto | Detected and selectable, with install/sign-in guidance; authenticated Antigravity use has not yet been observed in this beta |
| **Gemini CLI — API key / Enterprise** | its published models | Personal Google accounts are not supported; sign in with an API key or an enterprise Code Assist account |
| **Ollama** | every model you've pulled | Local, offline, free |
| **Custom clients** | any command you define | Point Crews at your own CLI |

**Local models get scoped tools.** In the default safe mode, file tools stay
inside the current workspace while shell, app-launch, connector, and delegation
tools are unavailable. Advanced integrations must be enabled deliberately.

**Per-chat model and effort**, changeable mid-conversation. Each message
remembers what it ran with.

---

## Watching the work

- **Live typing view.** An agent's file writes stream into the viewer as they
  are generated — you read the file before it exists on disk.
- **Follow-the-agent.** Whatever file the agent reads or writes opens in the
  middle and highlights in the tree. Shell-created files count too: Crews reads
  `>`, `>>` and `tee` targets out of commands.
- **Split viewer.** Two files side by side; three with one across the bottom;
  four in a grid. The newest touched file always takes a panel.
- **Eye toggle** to stop following when you want to stay put.
- **Syntax highlighting** for around forty languages, including extensionless
  scripts (it reads the shebang).
- **File tree** with **Code / Docs / All** filters, folding folders, and git
  status marks.
- **Previews** for images and other non-text files.

---

## Projects

- **Register any folder** as a project.
- Each project keeps its **own chats**, file tree, run command and site URL.
  Loose chats stay in Conversations; the two never mix.
- **Project self-awareness.** A project chat is told which project it is in,
  where the folder is, and that a viewer is following its file access — so
  "open the config file" works without pasting a path.
- **Scoped tooling.** Crews passes each project only the connectors it actually
  needs, detected from the project's own dependencies. Fewer tool schemas in
  context means noticeably cheaper turns.
- **Run** launches the app, game or binary you're building in its own window;
  **Open site** opens its URL. Both remembered per project.
- **Search and filter** projects by name or folder.

---

## Editing alongside the agent

- **Lock / unlock** any file in the viewer and type directly into it.
- **Restore points** — every manual save snapshots the previous version.
  Version control and backups remain the durable recovery layer.
- **Before/after diff** shown before any restore is applied. Nothing changes
  until you confirm.
- **Conflict-safe** — if an agent writes the file while you are typing, Crews
  asks instead of silently picking a winner.
- **Permissions preserved** — an executable script is still executable after a
  save. Writes are atomic.
- Editor backups are kept out of your project's git history automatically.

---

## Cost and usage

- **Live counters** during the turn. Shows tokens, cost and tool calls for each turn, when the assistant reports them.
  They move while the agent works, not after.
- **Tools breakdown** — click the tool chip for which tools ran, how often, and
  what they cost.
- **Cost estimate** per turn and per session.
- **Context meter** so you can see a chat getting expensive.
- **Provider usage limits**, including per-model windows, in Options.

---

## The panes

Every chat has these views, one click apart:

| Pane | What it's for |
|---|---|
| **Conversation** | The chat itself |
| **Work** | A kanban board of what the agent is doing |
| **Workers** | Sub-agents this chat spawned, live |
| **Delegate** | Hand a task to another agent |
| **Spawned** | Work that came out of delegation |
| **Artifacts** | Files and outputs the chat produced |
| **Terminal** | A real shell in the same window |
| **Memory** | Notes the agent carries between chats about this project |
| **Inspect** | The bridge's raw session view; review and redact before sharing |

---

## Conversation handling

- **Queueing** — send while a turn is running and it lines up instead of
  interrupting. Each queued message keeps its own model and effort, editable
  before it runs.
- **Copy** any message; the icon becomes a check mark, no popup.
- **Edit and rerun** your own messages in place.
- **Relay** a message to a different agent.
- **Handoff** a whole conversation to another agent with project context
  intact — manually, or offered automatically when context fills up.
- **Attachments** — images and files, by paperclip or **Ctrl+V**.
- **Rename, star, archive and delete** chats.
- **Scroll that stays put** — it never yanks you to the bottom mid-read.
- **Command palette** (`Ctrl+K`) for jumping anywhere.
- **Tabs** across the top for what's open, each closable.

---

## Settings

- **Response style** — house rules injected into every agent, e.g. plain words,
  no jargon.
- **Project memory** with an auto-update option and a note taker.
- **Orchestration** — Claude's sub-agent mode, Codex's sandbox level.
- **Handoff behaviour** — default target, when to offer, cheaper continuation
  models, automatic deployment of staged handoffs.
- **Custom clients** — add your own CLI as a first-class agent.
- **Direct connectors** — MCP servers you've configured, scoped per project.
- **Saved keys** — API keys for your own tooling, stored on this machine.
- **Display** — theme and layout.
- **Updates** — for Crews itself and for each agent CLI.

---

## Safety

- The bridge listens on **127.0.0.1 only**, behind a token generated on first
  run. Nothing on your network can reach it.
- **Approval prompts are on by default.** Turning them off is an explicit
  choice you make in the service file.
- **Credential paths are blocked** from tool reads, writes and searches —
  `~/.ssh`, cloud config, `.env`, keyrings, agent login files — at any depth,
  not just at the top of a search.
- The viewer can only write inside folders you registered as projects.
- Every manual edit is snapshotted before it is overwritten.
- Config and session files are created private to your user (`0700` / `0600`).
- **No Crews account, sync, or built-in telemetry.**

---

## Updating

Options → **Check for updates**. It reports whether a newer version exists and
what changed.

The public beta opens the verified download page and publishes `SHA256SUMS`.
In-place installation is disabled until the update manifest has an offline
signature whose public key is pinned in Crews.

Manual installation does not touch your chats or projects. Close Crews before
replacing application files. Only versions the maintainer deliberately publishes
ever appear.

The check fetches one small file from the project's website and sends nothing
about you — no identifier, no usage, no machine details.

---

## Where your data lives

Your projects and settings stay on your computer. What you type in a chat is sent to the assistant you picked.

Most Crews state is under `~/.config/crews/`: conversations,
attachments, registered projects, notes, memory, artifacts, optional saved keys,
and usage counts. Registered projects may also contain a gitignored
`.crews/` directory with mirrors or restore data.

The only thing that leaves the machine is what you send to an agent, which goes
to that CLI's provider under its own terms — exactly as if you had typed it in a
terminal. Ollama inference is local, but enabled tools and custom integrations
can access files or the network.

Full detail: [the guide, §12](GUIDE.md#12-your-data).

---

## What it does not do

Stated plainly so nothing surprises you.

- **Linux x86-64 only.** No macOS, no Windows, no ARM build.
- **Updates are manual during beta.** Verify downloads with `SHA256SUMS`.
- **One machine, one user.** No sync, no team features, no cloud, no sharing.
- **First-run setup detects supported clients, not provider sign-in.** Crews does
  not execute arbitrary custom commands during detection. Sign in with each
  provider's normal terminal flow, then rescan or add a compatible command in
  Options.
- **Your conversations are stored unencrypted**, like your source code. Use disk
  encryption if that matters to you.
- **Authenticated Antigravity use has not yet been observed in this beta.**
  It is detected and selectable, with install/sign-in guidance, but a real
  signed-in Antigravity turn has not been confirmed here.
- **Beta.** Rough edges exist. Please report them.
