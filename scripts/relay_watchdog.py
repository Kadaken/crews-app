#!/usr/bin/env python3
"""Watches Crews's bridge while a Relay pair is being tested live, for the
exact failure shapes found in the 2026-09-10 reliability audit:

  - a Relay pair silently losing its pairing (the bug the checkpoint
    protections for relay_role/model/effort/context were written for)
  - the stall watchdog itself hitting an exception (it now recovers and
    logs instead of dying, but a real hit is still worth knowing about)
  - a startup-maintenance pass failing
  - any turn getting killed by a time/cost cap

Polls, rather than a true tail -- simpler, and 10s is plenty responsive
for "did the pairing survive using it," not a hard real-time requirement.
Prints one flagged line the moment something shows up; otherwise stays
quiet. Ctrl+C to stop.
"""
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request

CONFIG_DIR = os.path.expanduser("~/.config/crews")
DEBUG_LOG = os.path.join(CONFIG_DIR, "debug.jsonl")
TOKEN_FILE = os.path.join(CONFIG_DIR, "bridge-token")
BRIDGE_URL = "http://127.0.0.1:8765"
POLL_SECONDS = 10

WATCHED_EVENTS = {
    "stall_watchdog_error",
    "startup_maintenance_step_failed",
    "turn_time_notice",
    "turn_limit_breach",
    "session_reset_context",
}


def _token():
    try:
        with open(TOKEN_FILE, encoding="utf-8") as fh:
            return fh.read().strip()
    except OSError:
        return ""


def _get(path, query=None):
    url = f"{BRIDGE_URL}{path}"
    if query:
        url += "?" + urllib.parse.urlencode(query)
    req = urllib.request.Request(url, headers={"X-Crews-Token": _token()})
    with urllib.request.urlopen(req, timeout=5) as resp:
        return json.loads(resp.read())


def _relay_pairs(sessions):
    pairs = {}
    for s in sessions:
        role = s.get("relay_role")
        partner = s.get("relay_partner_session_id")
        if role and partner:
            pairs[s["id"]] = {
                "role": role,
                "partner": partner,
                "title": s.get("title") or s.get("id"),
            }
    return pairs


def _flag(message):
    print(f"[relay-watchdog] {message}", flush=True)


def check_pairing(previous):
    try:
        sessions = _get("/sessions", {"scope": "all"}).get("sessions", [])
    except (urllib.error.URLError, ValueError, OSError) as error:
        _flag(f"could not reach the bridge to check pairing: {error}")
        return previous
    current = _relay_pairs(sessions)
    for sid, info in previous.items():
        if sid not in current:
            _flag(
                f"RELAY PAIR LOST -- {info['title']} ({sid}) was {info['role']}"
                f" paired with {info['partner']}, now shows no relay_role at all"
            )
        elif current[sid]["partner"] != info["partner"]:
            _flag(
                f"RELAY PARTNER CHANGED -- {info['title']} ({sid}) pointed at "
                f"{info['partner']}, now points at {current[sid]['partner']}"
            )
    if not previous and current:
        for sid, info in current.items():
            _flag(f"watching pair: {info['title']} ({sid}) as {info['role']}")
    return current


def tail_new_debug_lines(position):
    if not os.path.exists(DEBUG_LOG):
        return position
    with open(DEBUG_LOG, encoding="utf-8") as fh:
        fh.seek(position)
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                event = json.loads(line)
            except ValueError:
                continue
            kind = event.get("event") or event.get("type")
            if kind in WATCHED_EVENTS:
                _flag(f"{kind}: {json.dumps(event)[:400]}")
        return fh.tell()


def main():
    _flag(f"watching {DEBUG_LOG} and /sessions every {POLL_SECONDS}s. Ctrl+C to stop.")
    position = os.path.getsize(DEBUG_LOG) if os.path.exists(DEBUG_LOG) else 0
    pairs = {}
    try:
        pairs = check_pairing(pairs)
    except Exception as error:  # noqa: BLE001 - a watchdog must never crash itself
        _flag(f"startup pairing check failed: {error}")
    while True:
        time.sleep(POLL_SECONDS)
        try:
            position = tail_new_debug_lines(position)
        except Exception as error:  # noqa: BLE001
            _flag(f"debug-log check failed: {error}")
        try:
            pairs = check_pairing(pairs)
        except Exception as error:  # noqa: BLE001
            _flag(f"pairing check failed: {error}")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
