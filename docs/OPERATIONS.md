# Crews Next Operations

This guide is for checking, installing, restarting, and troubleshooting the live
desktop app on a local Linux workstation.

## Live Pieces

Crews Next has two live pieces:

- **Desktop app:** the Tauri window the user sees.
- **Backend bridge:** a local Python service on `127.0.0.1:8765` that talks to
  Claude, Codex, Gemini, Ollama, terminal tools, sessions, and local files.

The source checkout is not the same thing as the installed app. A source edit is
not visible until it is installed and the desktop window is relaunched.

## Installed Paths

| Path | What it is |
| --- | --- |
| `~/.local/bin/crews-next` | Launcher wrapper |
| `~/.local/share/crews-next/crews-next-bin` | Installed native desktop binary |
| `~/.local/share/crews-next/crews_server.py` | Installed backend bridge |
| `~/.local/bin/crews` | Flutter native launcher wrapper |
| `~/.local/share/crews/` | Installed Flutter native bundle |
| `~/.config/systemd/user/crews-next-server.service` | User service for the backend |
| `~/.config/crews-next/` | App data, sessions, config, logs |

## Check If The Live App Is Running

```bash
systemctl --user is-active crews-next-server.service
curl -sf http://127.0.0.1:8765/health && echo health_ok
pgrep -af '^~/.local/share/crews-next/crews-next-bin$'
```

Expected:

- The service is `active`.
- The health check prints `health_ok`.
- The GUI process exists if the app window is open.

## Check The Installed Backend Timestamp

```bash
server_pid=$(systemctl --user show crews-next-server.service -p MainPID --value)
ps -p "$server_pid" -o pid,lstart,cmd --no-headers
```

Use this when a source fix looks correct but the visible app still behaves like
the old version.

## Install Or Update

From the repository root:

```bash
bash install.sh
```

This command:

- checks required tools,
- installs JavaScript dependencies,
- builds the Svelte/Tauri app,
- installs the native binary,
- installs the Python backend bridge,
- restarts the backend service,
- installs the launcher and desktop entry,
- bumps the source version for the next build.

Do not run it while an agent turn is actively working. Restarting the backend can
interrupt the running Claude, Codex, or Gemini process.

## Install Native Shell

From the repository root:

```bash
./install-native.sh
```

This builds the Flutter native release bundle, installs
`~/.local/bin/crews`, writes the **Crews** app
menu entry, and starts the shared backend bridge if needed. It does not replace
the existing `crews-next` launcher.

## Relaunch The GUI

After a frontend or native change, relaunch the desktop app:

```bash
old_pids=$(pgrep -f '^~/.local/share/crews-next/crews-next-bin$' || true)
if [ -n "$old_pids" ]; then
  kill -TERM $old_pids || true
fi
systemd-run --user --unit=crews-next-gui --collect ~/.local/bin/crews-next
```

Backend-only changes can usually be deployed by copying the backend file and
restarting the service. Frontend, Rust, and CSS changes require `bash install.sh`
and a GUI relaunch.

For the Flutter native shell:

```bash
systemd-run --user --unit=crews-gui --collect ~/.local/bin/crews
```

## Validate Before Shipping

Use these checks for normal source changes:

```bash
python3 -m py_compile crews_server.py
python3 -m unittest discover -s tests
pnpm --dir ui-next check
pnpm --dir ui-next build
git diff --check
```

Use a full install for changes the user needs to see in the live app:

```bash
bash install.sh
```

Use a native install for Flutter shell changes:

```bash
./install-native.sh
```

## Logs

Backend service logs:

```bash
journalctl --user -u crews-next-server.service -n 120 --no-pager
```

Workbench debug log:

```bash
tail -120 ~/.config/crews-next/debug.jsonl
```

## Common Problems

| Symptom | Likely cause | What to check |
| --- | --- | --- |
| Source fix is not visible | Old installed binary or old backend is still running | Check process start time, run `bash install.sh`, relaunch GUI |
| Frontend/CSS change not visible | GUI window is still the old runtime | Relaunch from `~/.local/bin/crews-next` |
| Backend prompt/session change not visible | Backend service did not restart | `systemctl --user restart crews-next-server.service` |
| Agent session disappeared from native CLI picker | Native CLI filters by current working directory or source metadata | Check from the project directory and use native "all sessions" mode where available |
| App opens on the wrong monitor | Window manager placement state is stale | Move it once, close normally, reopen |
| A turn looks stuck | Agent process may still be running or waiting on a tool | Check Work Log, backend logs, and child processes of the backend PID |

## Safe Restart Rule

Before restarting the backend, check for child agent processes:

```bash
server_pid=$(systemctl --user show crews-next-server.service -p MainPID --value)
pgrep -P "$server_pid" -a || true
```

If this shows an active Claude, Codex, Gemini, or custom CLI process, confirm the
turn is complete or intentionally stop it before restarting.
