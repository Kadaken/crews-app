# Crews

This is the Flutter desktop application for **Crews**.

The native app owns its Python bridge and session data. It provides a native
Linux/Windows-oriented shell that can:

- read the existing per-user bridge token
- call the authenticated local bridge on `127.0.0.1:8765`
- list existing sessions
- show conversation messages
- show the Work Log
- stream a prompt through the existing `/send` route
- create, rename, and delete local Crews sessions through bridge routes
- update a session's model and effort from bridge-provided agent options
- render the existing Crews app icon and agent marks instead of placeholders
- retry transient bridge startup failures automatically
- show the same five-pane workspace strip: Conversation, Work Log, Spawned,
  Artifacts, and Terminal
- open a PTY-backed project terminal for the selected session through the local
  bridge, with live output polling and command input
- inspect shared project memory in-app through the bridge-backed
  `AGENT_STATE.md` read-only pane
- manage manual worker sessions through the native Workers pane, including
  listing jobs, delegating a bounded task, opening a worker, and stopping active
  workers
- create or inject continuation handoffs through the native Delegate pane using
  the existing Crews handoff bridge routes
- pick local files from the native composer, store them as session artifacts,
  show pending attachment chips, and send them to the selected agent
- drag files onto the native composer or paste clipboard images/copied files as
  session attachments
- open, rename, and delete session artifacts from the native Artifacts pane
- open native Options from the top bar, save reply/memory/handoff preferences,
  manage local keys, and connect direct MCP services through the existing bridge
- write saved local keys directly into a selected project `.env` file without
  showing the secret value in chat or copying it to the clipboard
- save native display scale from Options and scan/update local agent clients
  through the existing bridge-backed client update routes
- add, edit, and remove custom local CLI clients from native Options while
  preserving advanced config fields
- recover/import Claude, Codex, and Gemini native terminal sessions from the
  native session list through the existing bridge history sync route
- organize the native session list by newest, oldest, A-to-Z, or Z-to-A and run
  confirmed cleanup for old/non-current sessions
- keep explicit top workspace tabs, open selected sessions as tabs, and close
  tabs without deleting the underlying session
- restore native workspace tabs from the existing app config on startup and
  persist tab changes through the authenticated bridge without letting accidental
  empty startup saves wipe the saved tab strip

## Install

From the repository root:

```sh
./install-native.sh
```

This builds the Flutter Linux release bundle, installs:

- `~/.local/bin/crews`
- `~/.local/share/crews/`
- `~/.local/share/applications/com.kadaken.crews.desktop`

It also installs or starts the Native backend bridge service when needed.

## Run

```sh
crews
```

The native app reads:

```text
~/.config/crews/bridge-token
```

## Validate

```sh
~/.local/share/flutter/bin/flutter analyze
~/.local/share/flutter/bin/flutter test
~/.local/share/flutter/bin/flutter build linux
```

## Scope

This is the sole supported local Crews application.
