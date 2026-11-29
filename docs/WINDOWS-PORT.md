# Windows Port — build and package

One page: from a clone on the Windows VM to the zip a user double-clicks.
The port itself (bridge + app + terminal) is documented in
`HANDOFF - windows port.md` at the repo root; this covers producing a build.

## Build machine needs (once)

- Windows 10/11 x64.
- Flutter SDK on PATH (`flutter doctor` clean for Windows desktop).
- Visual Studio Build Tools with the "Desktop development with C++" workload (MSVC).
- Git.
- A real Python 3 (python.org) — only to smoke-test the bridge; it is never bundled.

## Clone → zip (exact steps)

```powershell
# 1. Clone where the pack script expects it (or pass -Repo later)
git clone <repo-url> C:\src\crews
cd C:\src\crews\app

# 2. Build the app
flutter config --enable-windows-desktop
flutter pub get
flutter build windows --release

# 3. Gates — run before packaging, both must be clean
flutter analyze
flutter test

# 4. Bridge tests (from the repo root)
cd C:\src\crews
python -m unittest discover tests

# 5. Package
powershell -ExecutionPolicy Bypass -File scripts\pack-windows.ps1
```

The zip lands at
`app\build\windows\x64\runner\crews-<version>-windows-x64.zip`
and prints `PACKOK <bytes>` on success. Version comes from `app/pubspec.yaml`.

## What the zip contains

- `READ ME FIRST.txt` — user-facing instructions, version stamped at pack time.
- `Install Crews.cmd` — copies app + bridge to `%LOCALAPPDATA%\crews`, shortcuts, Settings > Apps entry.
- `setup-bridge.ps1` — Python check (python → py fallback, Store stand-in rejected), pywinpty, owner-only ACL, sign-in task, health poll.
- `start-crews.cmd` — launcher: bridge up first, then the window.
- `Uninstall Crews.cmd` — app-only or everything; `remove everything\` explains the full wipe.
- `app\` — the Flutter release bundle + MSVC runtime DLLs.
- `bridge\` — `crews_server.py`, `commands.py`, `tools\crews_batch_server.py`, `tools\qwen_mcp_bridge.mjs`.
- `LICENSE.txt`.

The install layout is identical to `install-windows.ps1` (the build-from-source
installer), so either path can service a machine the other set up.

## User machine runtime requirements

- Windows 10/11 x64.
- Python 3 from python.org — required; the installer refuses the Microsoft Store stand-in and stops before copying anything. Python is deliberately NOT bundled.
- `pywinpty` — installed automatically by the installer via pip (in-app terminal).
- At least one agent CLI: Claude Code / Codex / Gemini CLI (npm, found via their Windows homes incl. `%APPDATA%\npm\*.cmd`) or Ollama.
- Claude sign-in must be done from Command Prompt, not PowerShell (PowerShell blocks npm's script shim).
- No MSVC redistributable needed — the three runtime DLLs ship in `app\`.

## Verification state

- The port (bridge, app, terminal, a real signed-in Claude turn) was live-verified on the `win11-build` VM — see `HANDOFF - windows port.md`.
- The packaged zip flow (`pack-windows.ps1` + the .cmd installers) is BUILT, mirrored from CodeOp's shipped installer, NOT yet executed on Windows.
- Not covered: running `pack-windows.ps1`, the Install/Uninstall cmds, and the Start-menu launcher on a real Windows machine; drag-and-drop in the app; synthetic mouse input under the VM.
