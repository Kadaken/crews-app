# Crews — the guide

Everything you need, in the order you'll need it. Fifteen minutes end to end.

- [1. Before you start](#1-before-you-start)
- [2. Install](#2-install)
- [3. The window](#3-the-window)
- [4. Your first chat](#4-your-first-chat)
- [5. Projects](#5-projects)
- [6. Watching an agent work](#6-watching-an-agent-work)
- [7. Editing a file yourself](#7-editing-a-file-yourself)
- [8. Costs and limits](#8-costs-and-limits)
- [9. Running your project](#9-running-your-project)
- [10. Working faster](#10-working-faster)
- [11. Settings worth knowing](#11-settings-worth-knowing)
- [12. Your data](#12-your-data)
- [13. Updating](#13-updating)
- [14. When something breaks](#14-when-something-breaks)

---

## 1. Before you start

Crews does not talk to any AI service itself. It drives
the command-line tools you already have. So you need **at least one** of these
installed and signed in:

| Agent | Get it | Signed in? |
|---|---|---|
| Claude Code | <https://claude.com/claude-code> | `claude` in a terminal |
| Codex | `npm i -g @openai/codex` | `codex` in a terminal |
| Antigravity | <https://antigravity.google/docs/cli/install> | `agy` in a terminal — authenticated Antigravity use has not yet been observed in this beta |
| Gemini CLI — API key / Enterprise | `npm i -g @google/gemini-cli` | `gemini` in a terminal, signed in with an API key or an enterprise Code Assist account (personal Google accounts are not supported) |
| Ollama (local models) | <https://ollama.com> | `ollama list` shows models |

If the CLI works in your terminal, Crews can usually drive it. Compatible with command-line AI assistants. Pick yours at setup and sign in with your own account.
Supported clients are detected automatically; other compatible command-line
clients require an explicit custom-client configuration. Never place an API
key directly in a custom command.

Also needed: **Linux x86-64** and **Python 3.10 or newer** (`python3 --version`).

---

## 2. Install

Pick one.

**AppImage** — one file for supported modern Linux x86-64 systems:

```bash
chmod +x Crews-*.AppImage
./Crews-*.AppImage
```

**Debian / Ubuntu:**

```bash
sudo dpkg -i crews_*_amd64.deb
```

**Tarball** — installs for your user only, and sets up the background service so
Crews is ready the moment you open it:

```bash
tar xzf crews-*-linux-x64.tar.gz
cd crews-*/
./install.sh
```

### What the "bridge" is

Crews is two pieces: the window you see, and a small Python program called the
**bridge** that actually launches the agents. The bridge listens on
`127.0.0.1:8765` — your machine only, behind a token generated on first run.
Nothing on your network can reach it.

The AppImage starts the bridge for you if it isn't already running. The tarball
installer registers it as a background service that starts with your session.

---

## 3. The window

Three columns.

**Left — the sidebar.** Two tabs:

- **Conversations** — loose chats that don't belong to a project.
- **Projects** — folders you registered. Click one to open it; click the arrow
  to expand its chats.

**Middle — the workspace.** In a project this is the file tree and the code
viewer. In a plain chat it is the conversation itself.

**Right — the chat.** Messages, the composer, and the model/effort controls
underneath it.

**Top — what's open.** Each open thing gets a tab, and each tab closes. That's
all the top bar is: your open windows, not a menu.

---

## 4. Your first chat

1. **Conversations → +**
2. Pick a client: Claude, Codex, Antigravity,
   Gemini CLI — API key / Enterprise, or a local Ollama model.
3. Type and press **Enter**. (**Shift+Enter** makes a new line.)

While it works:

- The **stop** button interrupts it.
- Typing a second message **queues** it — it sends when the current turn ends.
  It does not interrupt.
- Each queued message keeps the model and effort you chose for it, and you can
  change them per message before they run.

Under the composer:

- **Model** — swap mid-conversation. Claude: fable / opus / sonnet / haiku.
  Codex: its published models, read from the installed binary, so a new model
  shows up as soon as you update Codex.
- **Effort** — how hard it thinks. Higher costs more.
- The **paperclip** attaches an image or file; **Ctrl+V** pastes a screenshot
  straight in.

---

## 5. Projects

A project is any folder on your machine, plus the chats about it.

**Register one:** Projects tab → the **folder-plus** icon → pick the folder.

What you get:

- Its own chats, kept out of Conversations.
- Its file tree with **Code / Docs / All** filters and folding folders.
- A **Run** button (see §9).
- Chats that **know where they are** — a project chat is told which project and
  folder it's in, and that a viewer is following its file access. "Open the
  config file" just works; you don't have to paste paths.

Projects and loose chats never mix. A chat started inside a project stays in
that project.

---

## 6. Watching an agent work

This is the part that makes Crews different from a terminal.

- **It follows the agent.** Whichever file the agent reads or writes opens in
  the middle, and lights up in the tree — including files it creates through the
  shell.
- **You see the typing.** File writes stream into the viewer *as they are
  generated*, before they reach disk.
- **Several files split the view.** Two files sit side by side. Three put one
  across the bottom. Four make a grid. The newest file always takes a panel.
- **Colours.** Syntax highlighting for around forty languages, including
  scripts with no file extension.

The **eye** icon turns following off when you want to read something else while
the agent works. Turn it back on and it catches up.

---

## 7. Editing a file yourself

The viewer is read-only until you say otherwise.

1. Click the **lock** to unlock the file.
2. Type.
3. **Save.**

Every save keeps a **restore point** — a copy of what the file looked like
before. These are a convenience, not a substitute for version control and
backups.

To go back: open **restore points**, pick one, and you get a **before/after
diff** first. Nothing changes until you confirm.

If an agent writes the same file while you're typing, Crews **asks** instead of
quietly throwing away one of you.

Safety rails, always on: the viewer can only write inside folders you registered
as projects, and it refuses protected paths — `~/.ssh`, cloud config, `.env`
files, keyrings, agent login files. File permissions survive a save, so an
executable script stays executable.

---

## 8. Costs and limits

Shows tokens, cost and tool calls for each turn, when the assistant reports them.
The strip above the composer moves **while the turn runs**:

- **In / Out** — tokens sent and received.
- **Cache** — tokens read from cache, which are far cheaper than fresh ones.
- **Tools** — how many tool calls, and roughly what they cost. **Click it** for
  the breakdown: which tools ran and how often.
- **Cost** — a running estimate for the turn, and for the session.

**Context %** tells you how full the conversation is. When it climbs, the chat
gets more expensive per message — that's the moment to start a fresh one or hand
off.

**Usage limits** for each provider live in Options, including per-model windows,
so you can see how much of your plan is left.

---

## 9. Running your project

Each project has a **Viewer strip** with:

- **Run** — launches the app, game or binary you're building, in its own window.
  Crews guesses from the folder (a run script, a built binary, `npm run dev`);
  you can set the exact command yourself.
- **Open site** — opens the project's URL in your browser, for web projects.

The command and URL are remembered per project.

---

## 10. Working faster

- **Command palette** — `Ctrl+K`. Jump to any chat, project or action.
- **Copy** — the copy icon on any message. Turns into a check mark; no popup.
- **Edit and rerun** — the pencil on your own message: change it and send again.
- **Relay** — hand the message to a different agent.
- **Handoff** — pass a whole conversation to another agent with the project
  context intact, when a chat gets long or you want a second opinion.
- **Sub-agents** — let an agent spawn workers, and watch them in the worker view.
- **Terminal pane** — a real shell in the same window.
- **Inspect** — shows the bridge's raw session view. It can contain code, paths,
  remotes, prompts, and secrets; never paste it into a public report without
  reviewing and redacting it.

---

## 11. Settings worth knowing

Options is the gear icon.

- **Approval prompts.** By default an agent asks before it runs a tool. If you
  trust it and want speed, set `CREWS_UNSAFE_PERMISSIONS=1` in the
  bridge service. That is a deliberate choice — read §7's rails first.
- **Response style.** House rules injected into every agent, e.g. "answer in
  plain words, no jargon."
- **Project memory.** Notes an agent should carry between chats about a project.
- **Handoff behaviour.** Which agent receives handoffs, and when Crews offers one.
- **Direct connectors.** Experimental MCP servers you configured and trust.
  Connector writes are not part of the default beta safety promise.
- **Local keys.** Keys you store for your own tooling. They stay on this machine.

---

## 12. Your data

Plainly: **Your projects and settings stay on your computer. What you type in a chat is sent to the assistant you picked.**

Most state is kept under `~/.config/crews/`:

- Every conversation, in full, including the code and text in it
- Images and files you attach
- The list of project folders you registered, and file restore points
- Notes, memory, artifacts, saved keys
- Token and cost counts per chat

Registered projects may also contain a gitignored `.crews/` directory
with mirrors or restore data. Crews has no account, sync, or built-in telemetry;
its bridge is local to your machine.

The one thing that leaves your machine is **what you send to an agent**. That
goes to whichever CLI you signed into (Anthropic, OpenAI, Google) under that
provider's own terms and privacy policy, exactly as it would if you typed it in
a terminal. Ollama inference is local, but enabled tools and custom integrations
can access files or the network.

Deleting a chat removes its Crews-owned session data and artifacts; provider
native history is controlled separately by that provider. To remove everything,
close Crews and its bridge, delete the app-data folder above, and remove any
`.crews/` directories from registered projects. Options → **Your
data** → **Open folder** opens app data.

Two things to keep in mind, because they are true of any tool like this:

- Your conversations are stored **unencrypted**, like your source code is.
  Anyone with your login has them. Use disk encryption if that matters to you.
- If you paste a secret into a chat, it is now in a file on disk *and* it was
  sent to your agent provider. Don't paste secrets.

---

## 13. Updating

**Options → Crews updates → Check for updates.**

It tells you whether a newer version exists and shows what changed.

The beta opens the verified download page. Download the new AppImage, `.deb`, or
tarball and compare it with the published `SHA256SUMS` before installing.
In-place replacement is disabled until update manifests have an offline
signature with a public key pinned into Crews.

Close Crews before replacing the application files. Installing a downloaded beta
package does not remove your chats or registered projects.

A version only appears here when the maintainer publishes it. Work happening in
someone's working copy doesn't reach you.

The check reads one small file from the project's own website. Nothing is sent
about you — no id, no usage, no machine details.

---

## 14. When something breaks

**The window opens but nothing responds.** The bridge isn't running:

```bash
systemctl --user restart crews-bridge.service
curl -s http://127.0.0.1:8765/health
```

A healthy bridge answers with `"ok": true`.

**"Port already in use."** Crews is already running. It says so rather than
crashing — look for the existing window.

**An agent doesn't appear in the client list.** Its CLI isn't installed or isn't
signed in. Run it once in a terminal and check.

**A local model can't use tools.** Not every Ollama model supports tool calling.
Qwen3-coder and Qwen3 do.

**Anything else.** Open an issue with what you did, what happened, your distro,
and which agent. Review and redact diagnostics before sharing; raw **Inspect**
output can expose source code, paths, remotes, prompts, or credentials.

Problems and questions: support@kadaken.com
