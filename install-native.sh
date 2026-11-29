#!/usr/bin/env bash
# install-native.sh — build and install the Flutter Crews shell.
# Usage: ./install-native.sh
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
flutter_bin="${FLUTTER_BIN:-${HOME}/.local/share/flutter/bin/flutter}"
native_root="$root/app"
bundle_dir="$native_root/build/linux/x64/release/bundle"
app_data_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/crews"
bridge_dir="$app_data_dir/bridge"
install_bin="${HOME}/.local/bin/crews"
server_path="$bridge_dir/crews_server.py"
commands_path="$bridge_dir/commands.py"
verifier_path="$bridge_dir/ed25519_verify.py"
tool_dir="$bridge_dir/tools"
server_unit="${HOME}/.config/systemd/user/crews-bridge.service"
desktop_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/applications"
desktop_path="$desktop_dir/com.kadaken.crews.desktop"
icon_src="$native_root/assets/app/crews-icon.png"
icon_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/icons/hicolor/256x256/apps"

red() { printf '\033[0;31m%s\033[0m\n' "$*"; }
green() { printf '\033[0;32m%s\033[0m\n' "$*"; }
bold() { printf '\033[1m%s\033[0m\n' "$*"; }

need() {
    if ! command -v "$1" >/dev/null 2>&1; then
        red "MISSING: $1"
        exit 1
    fi
}

if [ ! -x "$flutter_bin" ]; then
    red "MISSING: Flutter at $flutter_bin"
    echo "Set FLUTTER_BIN=/path/to/flutter or install Flutter under ~/.local/share/flutter."
    exit 1
fi
need python3
need curl

bold "Building Crews…"
"$flutter_bin" --suppress-analytics --version >/dev/null
(cd "$native_root" && "$flutter_bin" build linux)

native_exe="$bundle_dir/crews"
if [ ! -x "$native_exe" ]; then
    red "Could not find built native executable: $native_exe"
    exit 1
fi

bold "Installing native bundle…"
mkdir -p "$app_data_dir" "$bridge_dir" "$(dirname "$install_bin")"
# REPLACE BY RENAME, NEVER IN PLACE.
#
# `cp -a` writes into the existing file. The running Crews has lib/libapp.so
# memory-mapped, so overwriting it changes the code under a live process --
# which killed it: SIGSEGV at 19:41:31 on 2026-09-02, the same second an
# install ran, while its owner was mid-conversation.
#
# Copying to a temporary name in the same folder and renaming over the target
# is atomic. The running process keeps the inode it already mapped and carries
# on untouched; the new file is what the next launch opens. This is why every
# package manager on the system does it this way.
#
# The old comment here claimed libapp.so "can be replaced while Crews is open".
# It can be replaced. It cannot be OVERWRITTEN.
#
# The launcher executable is still held ("Text file busy") and is the one thing
# that may fail; everything else lands, and the script says a restart is
# needed.
app_restart_needed=0
install_tree() {
    local src="$1" dest="$2"
    if [ -d "$src" ]; then
        mkdir -p "$dest"
        local child
        for child in "$src"/* "$src"/.[!.]*; do
            [ -e "$child" ] || continue
            install_tree "$child" "$dest/$(basename "$child")"
        done
        return 0
    fi
    local tmp="$dest.new.$$"
    if ! cp -a "$src" "$tmp" 2>/dev/null; then
        rm -f "$tmp" 2>/dev/null || true
        return 1
    fi
    if ! mv -f "$tmp" "$dest" 2>/dev/null; then
        rm -f "$tmp" 2>/dev/null || true
        return 1
    fi
    return 0
}
for entry in "$bundle_dir"/* "$bundle_dir"/.[!.]*; do
    [ -e "$entry" ] || continue
    if ! install_tree "$entry" "$app_data_dir/$(basename "$entry")"; then
        app_restart_needed=1
    fi
done
green "Native bundle installed -> $app_data_dir"

bold "Installing shared backend bridge if needed…"
mkdir -p "$bridge_dir" "$tool_dir" "$(dirname "$server_unit")"
server_changed=0
if [ ! -f "$server_path" ] || ! cmp -s "$root/crews_server.py" "$server_path"; then
    cp "$root/crews_server.py" "$server_path"
    chmod 755 "$server_path"
    server_changed=1
fi
if [ ! -f "$commands_path" ] || ! cmp -s "$root/commands.py" "$commands_path"; then
    cp "$root/commands.py" "$commands_path"
    chmod 644 "$commands_path"
    server_changed=1
fi
if [ ! -f "$verifier_path" ] || ! cmp -s "$root/ed25519_verify.py" "$verifier_path"; then
    cp "$root/ed25519_verify.py" "$verifier_path"
    chmod 644 "$verifier_path"
    server_changed=1
fi
if [ ! -f "$tool_dir/crews_batch_server.py" ] || ! cmp -s "$root/tools/crews_batch_server.py" "$tool_dir/crews_batch_server.py"; then
    cp "$root/tools/crews_batch_server.py" "$tool_dir/crews_batch_server.py"
    chmod 755 "$tool_dir/crews_batch_server.py"
    server_changed=1
fi
if [ ! -f "$tool_dir/qwen_mcp_bridge.mjs" ] || ! cmp -s "$root/tools/qwen_mcp_bridge.mjs" "$tool_dir/qwen_mcp_bridge.mjs"; then
    cp "$root/tools/qwen_mcp_bridge.mjs" "$tool_dir/qwen_mcp_bridge.mjs"
    chmod 755 "$tool_dir/qwen_mcp_bridge.mjs"
    server_changed=1
fi
# The commands the workbench gives its agents. This directory goes on the PATH
# of every agent process, so `crews-job` is a word an agent can type.
mkdir -p "$tool_dir/bin"
if [ ! -f "$tool_dir/bin/crews-job" ] || ! cmp -s "$root/tools/bin/crews-job" "$tool_dir/bin/crews-job"; then
    cp "$root/tools/bin/crews-job" "$tool_dir/bin/crews-job"
    chmod 755 "$tool_dir/bin/crews-job"
    server_changed=1
fi

# A fresh install is SAFE: agents ask before each tool. Anyone who has already
# chosen otherwise keeps their choice — their existing Environment= lines are
# carried across a reinstall rather than silently reset.
carried=""
if [ -f "$server_unit" ]; then
    carried="$(grep '^Environment=' "$server_unit" \
        | grep -v '^Environment=PYTHONUNBUFFERED=' || true)"
fi

cat > "$server_unit" <<EOF
[Unit]
Description=Crews client bridge
After=network.target

[Service]
Type=simple
WorkingDirectory=${bridge_dir}
ExecStart=/usr/bin/python3 ${server_path}
Restart=on-failure
RestartSec=1
Environment=PYTHONUNBUFFERED=1
# Agents ask before running each tool. To let them work without prompting,
# add:  Environment=CREWS_UNSAFE_PERMISSIONS=1
#
# Being told when somebody downloads your published app is OFF by default and
# is only useful to whoever publishes it. To turn it on, add:
#   Environment=CREWS_WATCH_DOWNLOADS=1
${carried}

[Install]
WantedBy=default.target
EOF

if command -v systemctl >/dev/null 2>&1; then
    systemctl --user daemon-reload >/dev/null 2>&1 || true
    systemctl --user enable crews-bridge.service >/dev/null 2>&1 || true
    if [ "$server_changed" -eq 1 ]; then
        # Restarting the bridge kills whatever turn it is running, and it used
        # to do that in silence: a sixteen-minute turn simply died mid-work
        # because an install happened to land. Ask first, and say so.
        # CREWS_INSTALL_FORCE=1 goes ahead anyway.
        token_file="$HOME/.config/crews/bridge-token"
        busy=""
        if [ -r "$token_file" ] && command -v curl >/dev/null 2>&1; then
            busy="$(curl -s --max-time 5 \
                -H "X-Crews-Token: $(cat "$token_file")" \
                http://127.0.0.1:8765/turn/active 2>/dev/null \
                | grep -o '"running": true' || true)"
        fi
        if [ -n "$busy" ] && [ "${CREWS_INSTALL_FORCE:-0}" != "1" ]; then
            echo
            # Wait, then finish the job. Telling the owner to "run this
            # again later" made a chore out of something a computer can watch
            # for: asked, fairly, "why am I running an install thing, why
            # can't you do it for me?"
            #
            # Detached so this script can exit now, and single: a second
            # install while one is already waiting must not leave two of these
            # racing to restart the same service.
            watcher="${XDG_RUNTIME_DIR:-/tmp}/crews-restart-when-idle"
            if [ -f "$watcher.pid" ] && kill -0 "$(cat "$watcher.pid" 2>/dev/null)" 2>/dev/null; then
                echo "A turn is running. The restart is ALREADY queued and will"
                echo "  happen on its own the moment that turn finishes."
            else
                cat > "$watcher.sh" <<'WATCH'
#!/usr/bin/env bash
# Restart the Crews bridge the moment nothing is running, and not before.
token_file="$HOME/.config/crews/bridge-token"
idle=0
for _ in $(seq 1 720); do
    running=""
    if [ -r "$token_file" ]; then
        running="$(curl -s --max-time 5 \
            -H "X-Crews-Token: $(cat "$token_file")" \
            http://127.0.0.1:8765/turn/active 2>/dev/null \
            | grep -o '"running": true' || true)"
    fi
    if [ -n "$running" ]; then idle=0; else idle=$((idle + 1)); fi
    # Four consecutive idle readings: a turn starting a moment after another
    # ends must not be killed by a restart that lands a second later.
    if [ "$idle" -ge 4 ]; then
        systemctl --user restart crews-bridge.service
        exit 0
    fi
    sleep 5
done
WATCH
                chmod +x "$watcher.sh"
                setsid "$watcher.sh" >"$watcher.log" 2>&1 &
                echo $! > "$watcher.pid"
                echo "A turn is running, so the bridge was NOT restarted - that"
                echo "  would kill it mid-work. The restart is queued and will"
                echo "  happen on its own the moment that turn finishes."
                echo "  Nothing for you to do."
            fi
            echo
        else
            systemctl --user restart crews-bridge.service >/dev/null 2>&1 || true
        fi
    else
        systemctl --user start crews-bridge.service >/dev/null 2>&1 || true
    fi
fi

cat > "$install_bin" <<EOF
#!/usr/bin/env bash
set -e
export PATH="\$HOME/.cargo/bin:\$HOME/.npm-global/bin:\$HOME/.local/bin:/usr/local/bin:/usr/bin:/usr/sbin:\$PATH"
server_url="http://127.0.0.1:8765/health"
if ! curl -sf "\$server_url" >/dev/null 2>&1; then
    systemctl --user start crews-bridge.service >/dev/null 2>&1 || true
fi
if ! curl -sf "\$server_url" >/dev/null 2>&1; then
    nohup /usr/bin/python3 "${server_path}" > /tmp/crews-bridge.log 2>&1 &
    for _attempt in 1 2 3 4 5 6 7 8 9 10; do
        curl -sf "\$server_url" >/dev/null 2>&1 && break
        sleep 0.2
    done
fi
exec "${app_data_dir}/crews" "\$@"
EOF
chmod 755 "$install_bin"
green "Native launcher installed -> $install_bin"

mkdir -p "$desktop_dir" "$icon_dir"
if [ -f "$icon_src" ]; then
    cp "$icon_src" "$icon_dir/com.kadaken.crews.png"
    command -v gtk-update-icon-cache >/dev/null 2>&1 && \
        gtk-update-icon-cache -f -t "${XDG_DATA_HOME:-${HOME}/.local/share}/icons/hicolor" >/dev/null 2>&1 || true
fi

cat > "$desktop_path" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=Crews
Comment=Native desktop workbench for Claude Code, Codex, Gemini CLI, and Ollama
Exec=${install_bin}
Icon=${icon_dir}/com.kadaken.crews.png
Terminal=false
Categories=Development;IDE;
Keywords=AI;agent;claude;codex;gemini;ollama;llm;
StartupWMClass=com.kadaken.crews
StartupNotify=true
EOF
green "Desktop entry installed -> $desktop_path"

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$desktop_dir" >/dev/null 2>&1 || true
fi
for kb in kbuildsycoca6 kbuildsycoca5; do
    command -v "$kb" >/dev/null 2>&1 && "$kb" --noincremental >/dev/null 2>&1 && break
done

echo ""
bold "Installed Crews."
echo "  Run:       crews"
echo "  App menu:  Crews"
echo "  Backend:   crews-bridge.service"
if [ "$app_restart_needed" -eq 1 ]; then
    echo ""
    bold "CLOSE AND REOPEN CREWS."
    echo "  It was running, so its launcher could not be replaced. The new"
    echo "  version is installed and starts as soon as you reopen the window."
fi
