#!/usr/bin/env bash
# One command for everything Crews's Section G ("do not regress") promises.
#
# Before this, every audit report could only say protected behaviour was
# "reasoned about, not re-run" -- an honest way of saying nobody checked.
# This script is the actual gate: it runs a real isolated cold start plus the
# existing focused tests that already cover the other seven categories, and
# stops (set -e) at the first failure instead of printing eight PASS lines
# no matter what happened.
#
# It never touches the installed app. Every path it creates or writes lives
# under one mode-0700 temporary directory, removed on exit; HOME and
# CREWS_CONFIG_DIR are overridden for every command it runs.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$root/app"

fail() { echo "protected-behaviour gate failed: $1" >&2; exit 1; }

for command_name in python3 curl; do
    command -v "$command_name" >/dev/null 2>&1 || \
        fail "required command is missing: $command_name"
done

flutter_bin="$(command -v flutter || true)"
if [ -z "$flutter_bin" ] && [ -x "$HOME/.local/share/flutter/bin/flutter" ]; then
    flutter_bin="$HOME/.local/share/flutter/bin/flutter"
fi
[ -n "$flutter_bin" ] || fail "required command is missing: flutter"

# Scratch-only, never /tmp and never a hardcoded owner path -- this gate's
# own throwaway root must never fall back to the system temp directory, and
# must derive the account's home from the runtime login database rather
# than trusting an externally overridden $HOME (which a caller, including
# this gate's own product/test paths above, may already have redirected
# into an isolated fixture). CREWS_SCRATCH_ROOT can override the base for a
# caller that already knows a good location; its default is always
# runtime-derived, never a literal path.
scratch_base="${CREWS_SCRATCH_ROOT:-$(python3 -c 'import os, pwd; print(os.path.join(pwd.getpwuid(os.getuid()).pw_dir, "Projects", "Scratch", "CREWS_PROTECTED_GATE"))')}"
mkdir -p "$scratch_base"
temp="$(mktemp -d "$scratch_base/run.XXXXXX")"
chmod 700 "$temp"
fake_home="$temp/home"
fake_config="$temp/config"
fixture_root="$temp/fixture"
mkdir -p "$fake_home" "$fake_config" "$fixture_root"

bridge_pid=""

cleanup() {
    if [ -n "$bridge_pid" ] && kill -0 "$bridge_pid" 2>/dev/null; then
        kill "$bridge_pid" 2>/dev/null || true
        wait "$bridge_pid" 2>/dev/null || true
    fi
    rm -rf -- "$temp"
    # Only this run's own directory is ever removed recursively, above.
    # The shared base can outlive this run (another instance may be using
    # it) -- rmdir is a no-op unless it is now genuinely empty.
    rmdir -- "$scratch_base" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# A spare localhost port, chosen fresh each run so this never collides with
# an already-running Crews or another instance of this script.
port="$(python3 -c '
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
')"

echo "== 1/8: Cold start under 10 seconds =="
start_ms="$(python3 -c 'import time; print(int(time.monotonic() * 1000))')"
HOME="$fake_home" CREWS_CONFIG_DIR="$fake_config" CREWS_PORT="$port" \
    python3 "$root/crews_server.py" >"$temp/server.log" 2>&1 &
bridge_pid=$!

ready=""
for _ in $(seq 1 100); do
    if ! kill -0 "$bridge_pid" 2>/dev/null; then
        cat "$temp/server.log" >&2 || true
        fail "the isolated bridge process exited before becoming ready"
    fi
    if curl -fsS -o /dev/null "http://127.0.0.1:$port/health" 2>/dev/null; then
        ready=1
        break
    fi
    now_ms="$(python3 -c 'import time; print(int(time.monotonic() * 1000))')"
    elapsed=$((now_ms - start_ms))
    if [ "$elapsed" -ge 10000 ]; then
        break
    fi
    sleep 0.1
done

end_ms="$(python3 -c 'import time; print(int(time.monotonic() * 1000))')"
elapsed_ms=$((end_ms - start_ms))
[ -n "$ready" ] || fail "cold start did not become ready within 10 seconds"
[ "$elapsed_ms" -lt 10000 ] || fail "cold start took ${elapsed_ms}ms, not under 10 seconds"
echo "PASS: cold start ready in ${elapsed_ms}ms (< 10000ms)"

kill "$bridge_pid" 2>/dev/null || true
wait "$bridge_pid" 2>/dev/null || true
bridge_pid=""

# The cold-start backend already created the isolated bridge token under
# $fake_config before it was stopped above. $port is free again now -- reuse
# it as the isolated port every Flutter-side bridge call in this gate must
# be pinned to, instead of the installed app's default 8765.

echo "== 2/8, 5/8, 8/8: focused Python checks =="
(
    cd "$root"
    HOME="$fake_home" CREWS_CONFIG_DIR="$fake_config" python3 -m unittest \
        tests.test_config_dir_override \
        tests.test_project_routes \
        tests.test_says_when_something_crashes \
        tests.test_crews_server.ProjectImageViewTests \
        tests.test_stale_checkpoint_protections
)

# The 13-project count/order invariant, run against the same real payload
# function and sort key the /projects route uses -- not a reimplementation
# of the algorithm, just a synthetic registry to drive it with.
HOME="$fake_home" CREWS_CONFIG_DIR="$fake_config" \
    CREWS_PROTECTED_FIXTURE_ROOT="$fixture_root" CREWS_PROTECTED_REPO_ROOT="$root" \
    python3 - <<'PY'
import datetime
import os
import sys

root = os.environ["CREWS_PROTECTED_FIXTURE_ROOT"]
sys.path.insert(0, os.environ["CREWS_PROTECTED_REPO_ROOT"])

import crews_server as srv
import commands

commands._PROJECT_DISCOVERY_BASES = ()

config = srv.load_json(srv.CONFIG_FILE, {}) or {}
if not isinstance(config, dict):
    config = {}
projects = {}
base_time = datetime.datetime(2026, 1, 1, tzinfo=datetime.timezone.utc)
for index in range(13):
    project_root = os.path.join(root, f"project-{index:02d}")
    os.makedirs(project_root, exist_ok=True)
    updated_at = (base_time + datetime.timedelta(minutes=index)).isoformat()
    projects[project_root] = {
        "root": project_root,
        "name": f"Fixture Project {index:02d}",
        "updated_at": updated_at,
    }
config["projects"] = projects
srv.save_json(srv.CONFIG_FILE, config)

payloads = commands._project_payloads(srv)
assert len(payloads) == 13, f"expected 13 projects, got {len(payloads)}"
updated_ats = [p["updated_at"] for p in payloads]
assert updated_ats == sorted(updated_ats, reverse=True), (
    f"projects are not in descending updated_at order: {updated_ats}"
)
print("PASS: 13-project fixture returns exactly 13 entries, newest first")
PY

echo "PASS: project list, ordering, and the 13-project fixture (test_project_routes + fixture)"
echo "PASS: external crash detection and reporting (test_says_when_something_crashes)"
echo "PASS: file tree and Code/Docs/All filter (ProjectImageViewTests)"

echo "== bridge-port isolation oracle (must run alone, before any other Flutter test touches this port) =="
(
    cd "$app_dir"
    env HOME="$fake_home" CREWS_CONFIG_DIR="$fake_config" CREWS_PORT="$port" \
        ${PUB_CACHE:+PUB_CACHE="$PUB_CACHE"} \
        "$flutter_bin" test test/protected_bridge_port_gate.dart
)
# The oracle above proves this pin is real, not decorative: the unmodified
# production CrewsBridge only reaches the isolated loopback oracle because
# this invocation carries this exact CREWS_PORT -- never the installed
# app's 8765. It runs alone, in its own Flutter invocation, and fully exits
# (closing its HttpServer in its own `finally`) before any other
# bridge-touching widget test below can share the port -- Flutter may run
# test files concurrently within one invocation, so a shared invocation
# could let another file's bridge traffic reach this same oracle.
echo "PASS: Flutter bridge traffic is pinned to the isolated port (protected_bridge_port_gate.dart)"

echo "== 3/8, 4/8, 6/8, 7/8: focused Dart checks =="
(
    cd "$app_dir"
    env HOME="$fake_home" CREWS_CONFIG_DIR="$fake_config" CREWS_PORT="$port" \
        ${PUB_CACHE:+PUB_CACHE="$PUB_CACHE"} \
        "$flutter_bin" test \
        test/platform_paths_test.dart \
        test/project_chat_scope_test.dart \
        test/project_chats_stay_with_projects_test.dart \
        test/account_limit_test.dart \
        test/numbers_mean_what_they_say_test.dart \
        test/code_highlight_test.dart \
        test/resize_handle_test.dart \
        test/project_preview_test.dart \
        test/widget_test.dart \
        test/relay_mode_setup_test.dart \
        test/protected_behaviour_widget_test.dart
)
# G3 (per-pane model and effort state): the two-control widget test drives
# two real, independently keyed SessionModelControls through their actual
# dropdowns and asserts each pane's rendered value, plus the backend reload
# test above proves the same isolation on disk -- not merely that a callback
# fired somewhere in widget_test.dart.
echo "PASS: per-pane model and effort state (protected_behaviour_widget_test.dart two-control test + test_stale_checkpoint_protections backend reload test)"
echo "PASS: limits/usage percentages (account_limit_test.dart, numbers_mean_what_they_say_test.dart)"
echo "PASS: viewer syntax highlighting (code_highlight_test.dart)"
# G7 (window layout, pane split state, collapsible sidebar): the divider-drag
# and stored-fraction assertions in protected_behaviour_widget_test.dart
# measure actual rendered pane widths; relay_mode_setup_test.dart's parsing
# checks prove a stored split fraction is restored and clamped.
# resize_handle_test.dart stays in this command as the divider's grab-target
# protection it actually is -- it is no longer credited with G7 as a whole.
echo "PASS: window layout, pane split state, and collapsible sidebar (protected_behaviour_widget_test.dart divider-drag + sidebar-collapse tests, relay_mode_setup_test.dart stored-fraction tests)"

echo "=================================================="
echo "ALL AUTOMATED PROTECTED-BEHAVIOUR ASSERTIONS PASSED"
echo ""
echo "NOT OBSERVED RUNNING (not automated, not claimed as PASS):"
echo "  - Physical desktop window placement and overall appearance."
echo "    Carried to the batched one-launch observation."
