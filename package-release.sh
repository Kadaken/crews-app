#!/usr/bin/env bash
# Build Linux x86-64 public-beta packages from tracked source only.
# Output: AppImage, portable tarball, deb, SHA256SUMS.
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"

# Flutter embeds build paths in native artifacts. Rebuild from a private,
# neutral temporary directory so the maintainer's home path cannot ship.
if [ "${CREWS_NEUTRAL_BUILD:-0}" != "1" ]; then
    neutral_parent="$(mktemp -d "${TMPDIR:-/tmp}/crews-release.XXXXXX")"
    chmod 700 "$neutral_parent"
    neutral="$neutral_parent/crews"
    cleanup_neutral() { rm -rf -- "$neutral_parent"; }
    trap cleanup_neutral EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    mkdir -p "$neutral"
    printf '\033[1m%s\033[0m\n' "Building from a neutral temporary directory"
    # Copy only tracked files. Ignored credentials, caches, screenshots, and
    # local release debris can never enter the build context.
    (cd "$root" && git ls-files -z | tar --null --files-from=- -cf -) |
        tar -xf - -C "$neutral"
    CREWS_FORBIDDEN_PATH="$root" CREWS_NEUTRAL_BUILD=1 \
        "$neutral/package-release.sh" "$@"
    rm -rf -- "$root/dist"
    mkdir -p "$root/dist"
    cp -a "$neutral/dist/." "$root/dist/"
    printf '\033[32m%s\033[0m\n' "Packages copied to $root/dist"
    exit 0
fi

app_dir="$root/app"
dist="$root/dist"
version="$(grep -m1 '^version:' "$app_dir/pubspec.yaml" | cut -d' ' -f2 | cut -d'+' -f1)"
appname="crews"
ui_binary="crews-ui"
pretty="Crews"

bold() { printf '\033[1m%s\033[0m\n' "$1"; }
warn() { printf '\033[33m%s\033[0m\n' "$1"; }
ok()   { printf '\033[32m%s\033[0m\n' "$1"; }
fail() { printf '\033[31m%s\033[0m\n' "$1" >&2; exit 1; }

want_all=1
[ "${1:-}" = "--appimage" ] && want_all=0

flutter_bin="${FLUTTER_BIN:-$HOME/.local/share/flutter/bin/flutter}"
[ -x "$flutter_bin" ] || fail "Flutter not found at $flutter_bin"

bold "Building $pretty $version (Linux x86-64 beta)"
rm -rf -- "$dist"
mkdir -p "$dist"

# Rust panic locations otherwise retain ~/.cargo and ~/.rustup source paths.
# Keep those useful locations non-identifying, and remap this neutral checkout
# as well so native plugins do not reveal a transient build directory.
release_rustflags="${RUSTFLAGS:-}"
release_rustflags="${release_rustflags:+$release_rustflags }--remap-path-prefix=$HOME=/usr/src/crews-home"
release_rustflags="$release_rustflags --remap-path-prefix=$root=/usr/src/crews"
(cd "$app_dir" && RUSTFLAGS="$release_rustflags" \
    "$flutter_bin" build linux --release >/dev/null)
bundle="$app_dir/build/linux/x64/release/bundle"
[ -x "$bundle/$appname" ] || fail "build produced no $appname executable"

# libdartjni.so is the Java bridge of package:jni, pulled in only through
# path_provider_android. Linux never loads it (path_provider_linux answers
# there), and it needs libjvm.so, which most Linux machines do not have, so the
# release verifier rejects any package that carries it. Drop it, and fail if
# anything in the bundle still links to it.
rm -f "$bundle/lib/libdartjni.so"
for elf in "$bundle/$appname" "$bundle"/lib/*.so; do
    if readelf -d "$elf" 2>/dev/null | grep -q 'NEEDED.*\[libdartjni\.so\]'; then
        fail "$elf links to libdartjni.so, which the Linux package leaves out"
    fi
done

# A final artifact must not contain the source checkout or maintainer home.
path_leak=0
if [ -n "${CREWS_FORBIDDEN_PATH:-}" ] && \
   grep -R -a -F -l -- "$CREWS_FORBIDDEN_PATH" "$bundle" >/dev/null 2>&1; then
    path_leak=1
fi
if grep -R -a -F -l -- "$HOME/" "$bundle" >/dev/null 2>&1; then
    path_leak=1
fi
if [ "$path_leak" = "1" ]; then
    fail "release bundle contains a maintainer filesystem path"
fi
ok "  release bundle built without maintainer paths"

write_runtime_launcher() {
    local target="$1"
    cat > "$target/$appname" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
umask 077
payload="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
config="$HOME/.config/crews"
data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
mkdir -p "$config"
chmod 700 "$config" 2>/dev/null || true

command -v python3 >/dev/null 2>&1 || {
    echo "Crews requires Python 3.10 or newer." >&2
    exit 1
}
python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 10) else 1)' || {
    echo "Crews requires Python 3.10 or newer." >&2
    exit 1
}

bridge_port="${CREWS_PORT:-8765}"
case "$bridge_port" in
    ''|*[!0-9]*)
        echo "CREWS_PORT must be a number from 1024 through 65535." >&2
        exit 1
        ;;
esac
if [ "$bridge_port" -lt 1024 ] || [ "$bridge_port" -gt 65535 ]; then
    echo "CREWS_PORT must be a number from 1024 through 65535." >&2
    exit 1
fi
export CREWS_PORT="$bridge_port"
bridge_url="http://127.0.0.1:$bridge_port/health"

version_file="$payload/data/flutter_assets/version.json"
payload_version="$(python3 -c \
    'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["version"])' \
    "$version_file" 2>/dev/null || true)"
case "$payload_version" in
    ''|*[!0-9A-Za-z._-]*)
        echo "Crews package version metadata is invalid." >&2
        exit 1
        ;;
esac

# AppImages are mounted only for the life of their UI process. Copy the Python
# bridge and its helper tools to an immutable, versioned per-user directory so
# background turns remain valid after that mount disappears.
runtime_parent="$data_home/crews/bridge-runtimes"
# A runtime cached by an older package of this version lacks the verifier.
runtime_dir="$runtime_parent/$payload_version+ed25519"
runtime_complete="$runtime_dir/.complete"
mkdir -p "$runtime_parent"
chmod 700 "$runtime_parent" 2>/dev/null || true
if [ -d "$runtime_dir" ] && [ ! -f "$runtime_complete" ]; then
    rm -rf -- "$runtime_dir"
fi
if [ ! -f "$runtime_complete" ]; then
    runtime_tmp="$(mktemp -d "$runtime_parent/.${payload_version}.XXXXXX")"
    mkdir -p "$runtime_tmp/bridge/tools/bin" "$runtime_tmp/data/flutter_assets"
    cp "$payload/bridge/crews_server.py" "$payload/bridge/commands.py" \
        "$payload/bridge/ed25519_verify.py" \
        "$runtime_tmp/bridge/"
    cp "$payload/bridge/tools/crews_batch_server.py" \
        "$payload/bridge/tools/qwen_mcp_bridge.mjs" \
        "$runtime_tmp/bridge/tools/"
    cp "$payload/bridge/tools/bin/crews-job" "$runtime_tmp/bridge/tools/bin/"
    chmod 755 "$runtime_tmp/bridge/tools/bin/crews-job"
    cp "$version_file" "$runtime_tmp/data/flutter_assets/version.json"
    printf '%s\n' "$payload_version" > "$runtime_tmp/VERSION"
    : > "$runtime_tmp/.complete"
    if ! mv -T -- "$runtime_tmp" "$runtime_dir" 2>/dev/null; then
        rm -rf -- "$runtime_tmp"
    fi
fi
for runtime_file in \
    "$runtime_dir/bridge/crews_server.py" \
    "$runtime_dir/bridge/commands.py" \
    "$runtime_dir/bridge/ed25519_verify.py" \
    "$runtime_dir/bridge/tools/crews_batch_server.py" \
    "$runtime_dir/bridge/tools/qwen_mcp_bridge.mjs" \
    "$runtime_dir/bridge/tools/bin/crews-job" \
    "$runtime_dir/data/flutter_assets/version.json"; do
    [ -f "$runtime_file" ] || {
        echo "Crews could not install its local bridge runtime." >&2
        exit 1
    }
done

bridge_version_file="$config/bridge-$bridge_port.version"
bridge_pid_file="$config/bridge-$bridge_port.pid"
bridge_log="$config/bridge-$bridge_port.log"

bridge_ready() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsS --max-time 1 "$bridge_url" 2>/dev/null |
            grep -q '"app": "crews"'
    else
        python3 -c 'import json,sys,urllib.request; p=json.load(urllib.request.urlopen(sys.argv[1],timeout=1)); raise SystemExit(0 if p.get("app")=="crews" else 1)' "$bridge_url" >/dev/null 2>&1
    fi
}

bridge_version() {
    python3 -c 'import json,sys,urllib.request; p=json.load(urllib.request.urlopen(sys.argv[1],timeout=1)); print(p.get("version") or "")' "$bridge_url" 2>/dev/null || true
}

if bridge_ready; then
    running_version="$(bridge_version)"
    if [ "$running_version" != "$payload_version" ]; then
        echo "A different Crews bridge is already using port $bridge_port." >&2
        echo "Close running Crews work, stop the old bridge, and reopen the app." >&2
        exit 1
    fi
else
    nohup env CREWS_PORT="$bridge_port" \
        python3 "$runtime_dir/bridge/crews_server.py" \
        >>"$bridge_log" 2>&1 </dev/null &
    bridge_pid=$!
    for _attempt in $(seq 1 50); do
        if bridge_ready && [ -s "$config/bridge-token" ]; then break; fi
        kill -0 "$bridge_pid" 2>/dev/null || break
        sleep 0.1
    done
    if bridge_ready && [ "$(bridge_version)" = "$payload_version" ] && \
       [ -s "$config/bridge-token" ]; then
        printf '%s\n' "$payload_version" > "$bridge_version_file.tmp.$$"
        mv -f -- "$bridge_version_file.tmp.$$" "$bridge_version_file"
        printf '%s\n' "$bridge_pid" > "$bridge_pid_file.tmp.$$"
        mv -f -- "$bridge_pid_file.tmp.$$" "$bridge_pid_file"
    fi
fi

if ! bridge_ready || [ "$(bridge_version)" != "$payload_version" ] || \
   [ ! -s "$config/bridge-token" ]; then
    echo "Crews could not start its local bridge. See $bridge_log" >&2
    exit 1
fi
exec "$payload/crews-ui" "$@"
EOF
    chmod 755 "$target/$appname"
}

stage_payload() {
    local target="$1"
    mkdir -p "$target/bridge/tools/bin" "$target/docs"
    cp -a "$bundle/." "$target/"
    mv "$target/$appname" "$target/$ui_binary"
    cp "$root/crews_server.py" "$root/commands.py" "$root/ed25519_verify.py" \
        "$target/bridge/"
    cp "$root/tools/crews_batch_server.py" "$target/bridge/tools/"
    cp "$root/tools/qwen_mcp_bridge.mjs" "$target/bridge/tools/"
    cp "$root/tools/bin/crews-job" "$target/bridge/tools/bin/"
    chmod 755 "$target/bridge/tools/bin/crews-job"
    cp "$root/LICENSE" "$root/README.md" "$target/"
    for document in PRIVACY.md SECURITY_MODEL.md BETA_CHECKLIST.md THIRD_PARTY_NOTICES.md OFL-1.1.txt LOBE_ICONS_MIT.txt; do
        [ -f "$root/docs/$document" ] || fail "missing release document: docs/$document"
        cp "$root/docs/$document" "$target/docs/"
    done
    printf '{"version":"%s"}\n' "$version" \
        > "$target/data/flutter_assets/version.json"
    write_runtime_launcher "$target"
}

desktop_entry() {
    cat <<EOF
[Desktop Entry]
Type=Application
Name=$pretty
Comment=One desk for local AI coding clients
Exec=$appname
Icon=$appname
Categories=Development;IDE;
Terminal=false
StartupWMClass=com.kadaken.crews
EOF
}

appimagetool="${APPIMAGETOOL:-$(command -v appimagetool || true)}"
if [ -x "$appimagetool" ]; then
    bold "AppImage"
    appdir="$dist/AppDir"
    mkdir -p "$appdir/usr/bin" "$appdir/usr/share/applications" \
        "$appdir/usr/share/icons/hicolor/256x256/apps"
    stage_payload "$appdir/usr/bin"
    desktop_entry > "$appdir/usr/share/applications/$appname.desktop"
    cp "$appdir/usr/share/applications/$appname.desktop" "$appdir/$appname.desktop"
    icon_src="$app_dir/assets/app/crews-icon.png"
    if [ -f "$icon_src" ]; then
        cp "$icon_src" "$appdir/usr/share/icons/hicolor/256x256/apps/$appname.png"
        cp "$icon_src" "$appdir/$appname.png"
    fi
    cat > "$appdir/AppRun" <<'EOF'
#!/usr/bin/env bash
here="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
exec "$here/usr/bin/crews" "$@"
EOF
    chmod 755 "$appdir/AppRun"
    (cd "$dist" && ARCH=x86_64 "$appimagetool" AppDir \
        "$dist/${pretty// /_}-$version-x86_64.AppImage" >/dev/null 2>&1)
    rm -rf -- "$appdir"
    ok "  AppImage built"
else
    fail "appimagetool not found or not executable (set APPIMAGETOOL=/path)"
fi

if [ "$want_all" = "1" ]; then
    bold "Portable tarball"
    tar_dir="$dist/$appname-$version"
    mkdir -p "$tar_dir"
    stage_payload "$tar_dir"
    desktop_entry > "$tar_dir/$appname.desktop"
    cat > "$tar_dir/install.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
target="$HOME/.local/share/crews"
mkdir -p "$target" "$HOME/.local/bin" "$HOME/.local/share/applications" \
    "$HOME/.local/share/icons/hicolor/256x256/apps"
cp -a "$here/." "$target/"
cat > "$HOME/.local/bin/crews" <<LAUNCH
#!/usr/bin/env bash
exec "$target/crews" "\$@"
LAUNCH
chmod 755 "$HOME/.local/bin/crews"
sed "s|^Exec=.*|Exec=$HOME/.local/bin/crews|" \
    "$here/crews.desktop" \
    > "$HOME/.local/share/applications/crews.desktop"
if [ -f "$here/crews-icon.png" ]; then
    cp "$here/crews-icon.png" \
        "$HOME/.local/share/icons/hicolor/256x256/apps/crews.png"
fi
echo "Installed. Run crews or open it from your app menu."
EOF
    chmod 755 "$tar_dir/install.sh"
    [ -f "$app_dir/assets/app/crews-icon.png" ] && \
        cp "$app_dir/assets/app/crews-icon.png" "$tar_dir/crews-icon.png"
    (cd "$dist" && tar --owner=0 --group=0 --numeric-owner -czf "$appname-$version-linux-x64.tar.gz" "$appname-$version")
    rm -rf -- "$tar_dir"
    ok "  tarball built"

    if command -v dpkg-deb >/dev/null 2>&1; then
        bold "deb"
        deb="$dist/deb"
        mkdir -p "$deb/DEBIAN" "$deb/opt/$appname" \
            "$deb/usr/share/applications" \
            "$deb/usr/share/icons/hicolor/256x256/apps" "$deb/usr/bin"
        stage_payload "$deb/opt/$appname"
        desktop_entry > "$deb/usr/share/applications/$appname.desktop"
        [ -f "$app_dir/assets/app/crews-icon.png" ] && cp \
            "$app_dir/assets/app/crews-icon.png" \
            "$deb/usr/share/icons/hicolor/256x256/apps/$appname.png"
        ln -s "/opt/$appname/$appname" "$deb/usr/bin/$appname"
        cat > "$deb/DEBIAN/control" <<EOF
Package: $appname
Version: $version
Section: devel
Priority: optional
Architecture: amd64
Depends: python3 (>= 3.10), bash, xdg-utils, libgtk-3-0, libglib2.0-0, libepoxy0, libstdc++6
Maintainer: Kadaken <support@kadaken.com>
Homepage: https://kadaken.com
Description: Local desktop workbench for AI coding clients
 Run supported AI coding clients side by side with local project visibility.
EOF
        dpkg-deb --build --root-owner-group "$deb" \
            "$dist/${appname}_${version}_amd64.deb" >/dev/null
        rm -rf -- "$deb"
        ok "  deb built"
    else
        fail "dpkg-deb not found — cannot build the required deb package"
    fi
fi

(cd "$dist" && find . -maxdepth 1 -type f ! -name SHA256SUMS -printf '%f\0' |
    sort -z | xargs -0 sha256sum > SHA256SUMS)
ok "  SHA256SUMS written"

bold "Done"
find "$dist" -maxdepth 1 -type f -printf '  %f  %k KB\n' | sort
