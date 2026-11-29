#!/usr/bin/env bash
# Inspect every public Linux release artifact without installing it.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
dist="$root/dist"
version="$(grep -m1 '^version:' "$root/app/pubspec.yaml" | cut -d' ' -f2 | cut -d'+' -f1)"
appimage_name="Crews-$version-x86_64.AppImage"
tarball_name="crews-$version-linux-x64.tar.gz"
deb_name="crews_${version}_amd64.deb"
temp="$(mktemp -d "${TMPDIR:-/tmp}/crews-verify.XXXXXX")"
chmod 700 "$temp"
trap 'rm -rf -- "$temp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

fail() { echo "release verification failed: $1" >&2; exit 1; }

for command_name in file ldd objdump sha256sum tar dpkg-deb python3; do
    command -v "$command_name" >/dev/null 2>&1 || \
        fail "required verifier command is missing: $command_name"
done

expected_artifacts="$(printf '%s\n' "$appimage_name" "$tarball_name" "$deb_name" | sort)"
actual_artifacts="$(find "$dist" -maxdepth 1 -type f ! -name SHA256SUMS \
    -printf '%f\n' 2>/dev/null | sort)"
[ "$actual_artifacts" = "$expected_artifacts" ] || \
    fail "dist must contain exactly the AppImage, tarball, and deb for $version"
[ -s "$dist/SHA256SUMS" ] || fail "missing SHA256SUMS"

checksum_artifacts="$(awk 'NF == 2 {name=$2; sub(/^\*/, "", name); print name}' \
    "$dist/SHA256SUMS" | sort)"
[ "$checksum_artifacts" = "$expected_artifacts" ] || \
    fail "SHA256SUMS must list all and only the three release artifacts"
[ "$(wc -l < "$dist/SHA256SUMS")" -eq 3 ] || \
    fail "SHA256SUMS has an unexpected number of entries"
(cd "$dist" && sha256sum --strict -c SHA256SUMS >/dev/null) || \
    fail "checksum mismatch"

validate_desktop_file() {
    local desktop="$1"
    [ -f "$desktop" ] || fail "missing desktop entry: $desktop"
    grep -Fxq 'Exec=crews' "$desktop" || \
        fail "desktop entry has the wrong executable"
    grep -Fxq 'StartupWMClass=com.kadaken.crews' "$desktop" || \
        fail "desktop entry has the wrong window class"
    if command -v desktop-file-validate >/dev/null 2>&1; then
        desktop-file-validate "$desktop" || fail "invalid desktop entry"
    fi
}

assert_payload() {
    local payload="$1"
    local ui="$payload/crews-ui"
    local version_file="$payload/data/flutter_assets/version.json"
    local glibc_max

    [ -x "$payload/crews" ] || fail "missing runtime launcher"
    [ -x "$ui" ] || fail "missing UI executable"
    [ -f "$payload/bridge/crews_server.py" ] || fail "missing bridge"
    [ -f "$payload/bridge/commands.py" ] || fail "missing bridge commands"
    [ -f "$payload/bridge/ed25519_verify.py" ] || fail "missing bridge signature verifier"
    [ -f "$payload/bridge/tools/crews_batch_server.py" ] || fail "missing batch tools"
    [ -x "$payload/bridge/tools/bin/crews-job" ] || fail "missing or unrunnable crews-job"
    [ -f "$payload/bridge/tools/qwen_mcp_bridge.mjs" ] || fail "missing Qwen bridge"
    [ -f "$payload/LICENSE" ] || fail "missing application license"
    [ -f "$payload/README.md" ] || fail "missing README"
    for document in \
        PRIVACY.md SECURITY_MODEL.md BETA_CHECKLIST.md \
        THIRD_PARTY_NOTICES.md OFL-1.1.txt LOBE_ICONS_MIT.txt; do
        [ -f "$payload/docs/$document" ] || fail "missing release document: $document"
    done

    bash -n "$payload/crews" || fail "invalid runtime launcher"
    if ! python3 - "$version_file" "$version" <<'PY'
import json
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
expected = sys.argv[2]
try:
    payload = json.loads(path.read_text(encoding="utf-8"))
except (OSError, ValueError):
    raise SystemExit(1)
raise SystemExit(0 if payload == {"version": expected} else 1)
PY
    then
        fail "missing or invalid packaged version metadata"
    fi

    file -Lb "$ui" | grep -qE 'ELF 64-bit.*x86-64' || \
        fail "UI is not a Linux x86-64 executable"
    : > "$temp/elf-symbols.txt"
    while IFS= read -r -d '' elf_candidate; do
        file -Lb "$elf_candidate" | grep -q '^ELF ' || continue
        # Flutter plugins resolve the bundled engine through the runner's
        # $ORIGIN/lib search path. ldd on a plugin in isolation does not inherit
        # that runner path, so provide the payload library directory explicitly.
        if LD_LIBRARY_PATH="$payload/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
            ldd "$elf_candidate" 2>&1 | grep -q 'not found'; then
            fail "payload ELF has an unresolved shared-library dependency: $elf_candidate"
        fi
        objdump -T "$elf_candidate" 2>/dev/null >> "$temp/elf-symbols.txt" || true
    done < <(find "$payload" -type f -print0)
    glibc_max="$(sed -n 's/.*(GLIBC_\([0-9][0-9.]*\)).*/\1/p' \
        "$temp/elf-symbols.txt" | sort -V | tail -1)"
    [ -n "$glibc_max" ] || fail "could not determine the UI GLIBC requirement"
    if [ "$(printf '%s\n' '2.35' "$glibc_max" | sort -V | tail -1)" != '2.35' ]; then
        fail "UI requires GLIBC $glibc_max; Ubuntu 22.04 supports at most 2.35"
    fi

    if find "$payload" \
        \( -type f \( -name 'blender_ui_lightning.py' -o -name '*.blend' -o -name '*.pyc' \) \
        -o -type d -name '__pycache__' \) -print -quit | grep -q .; then
        fail "development-only files entered the payload"
    fi
    # The neutral, random /tmp build root may remain in Dart/native diagnostic
    # strings. It identifies no person or checkout. Reject the real maintainer
    # checkout and home paths, which are the privacy-sensitive values.
    for forbidden in "${CREWS_FORBIDDEN_PATH:-}" "$HOME/"; do
        [ -n "$forbidden" ] || continue
        if grep -R -a -F -l -- "$forbidden" "$payload" >/dev/null 2>&1; then
            fail "payload contains forbidden build path: $forbidden"
        fi
    done
}

smoke_bridge() (
    set -e
    local payload="$1"
    local smoke_home="$temp/clean-home"
    local port pid token mode
    mkdir -p "$smoke_home"
    chmod 700 "$smoke_home"
    port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
    HOME="$smoke_home" CREWS_PORT="$port" \
        python3 "$payload/bridge/crews_server.py" \
        >"$temp/bridge-smoke.log" 2>&1 &
    pid=$!
    cleanup_bridge() {
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    }
    trap cleanup_bridge EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    for _attempt in $(seq 1 50); do
        if python3 - "$port" <<'PY' >/dev/null 2>&1
import json
import sys
import urllib.request

payload = json.load(urllib.request.urlopen(f"http://127.0.0.1:{sys.argv[1]}/health", timeout=0.2))
raise SystemExit(0 if payload.get("app") == "crews" and payload.get("version") else 1)
PY
        then
            break
        fi
        kill -0 "$pid" 2>/dev/null || fail "clean-install bridge exited early"
        sleep 0.1
    done
    python3 - "$port" "$version" <<'PY' >/dev/null 2>&1 || fail "clean-install bridge did not become healthy"
import json
import sys
import urllib.request

payload = json.load(urllib.request.urlopen(f"http://127.0.0.1:{sys.argv[1]}/health", timeout=1))
raise SystemExit(0 if payload.get("app") == "crews" and payload.get("version") == sys.argv[2] else 1)
PY
    token="$smoke_home/.config/crews/bridge-token"
    [ -s "$token" ] || fail "clean install did not create a bridge token"
    mode="$(stat -c '%a' "$token")"
    [ "$mode" = "600" ] || fail "bridge token permissions are $mode, expected 600"
)

tarball="$dist/$tarball_name"
mkdir -p "$temp/tar"
tar xzf "$tarball" -C "$temp/tar"
tar_payload="$temp/tar/crews-$version"
assert_payload "$tar_payload"
validate_desktop_file "$tar_payload/crews.desktop"
[ -f "$tar_payload/crews-icon.png" ] || fail "tarball icon is missing"
bash -n "$tar_payload/install.sh" || fail "tarball installer has invalid shell syntax"
smoke_bridge "$tar_payload"

deb="$dist/$deb_name"
mkdir -p "$temp/deb"
dpkg-deb -x "$deb" "$temp/deb"
deb_payload="$temp/deb/opt/crews"
assert_payload "$deb_payload"
[ "$(dpkg-deb -f "$deb" Package)" = 'crews' ] || \
    fail "deb package name is wrong"
[ "$(dpkg-deb -f "$deb" Version)" = "$version" ] || fail "deb version is wrong"
[ "$(dpkg-deb -f "$deb" Architecture)" = 'amd64' ] || fail "deb architecture is wrong"
deb_depends="$(dpkg-deb -f "$deb" Depends)"
for dependency in python3 bash xdg-utils libgtk-3-0 libglib2.0-0 libepoxy0 libstdc++6; do
    if ! printf '%s\n' "$deb_depends" | tr ',' '\n' | \
        sed 's/[[:space:]]*(.*)//; s/^[[:space:]]*//; s/[[:space:]]*$//' | \
        grep -Fxq "$dependency"; then
        fail "deb dependency is missing: $dependency"
    fi
done
[ -L "$temp/deb/usr/bin/crews" ] || fail "deb launcher link missing"
[ "$(readlink "$temp/deb/usr/bin/crews")" = \
    '/opt/crews/crews' ] || \
    fail "deb launcher link has the wrong target"
validate_desktop_file "$temp/deb/usr/share/applications/crews.desktop"
[ -f "$temp/deb/usr/share/icons/hicolor/256x256/apps/crews.png" ] || \
    fail "deb icon is missing"

appimage="$dist/$appimage_name"
[ -x "$appimage" ] || fail "AppImage is not executable"
file -Lb "$appimage" | grep -qE 'ELF 64-bit.*x86-64' || \
    fail "AppImage is not Linux x86-64"
mkdir -p "$temp/appimage"
(cd "$temp/appimage" && "$appimage" --appimage-extract >/dev/null)
appimage_root="$temp/appimage/squashfs-root"
assert_payload "$appimage_root/usr/bin"
[ -x "$appimage_root/AppRun" ] || fail "AppRun missing"
bash -n "$appimage_root/AppRun" || fail "AppRun has invalid shell syntax"
validate_desktop_file "$appimage_root/crews.desktop"
[ -f "$appimage_root/crews.png" ] || fail "AppImage icon is missing"

echo "release artifacts verified"
