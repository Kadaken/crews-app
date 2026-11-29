"""CREWS_CONFIG_DIR lets a test build point at its own config folder.

CONFIG_DIR was a hardcoded ~/.config/crews constant, so a
repo build running on a spare port during this audit still read and wrote
the installed user's real keys, sessions, and settings -- there was no way
to give a test run its own folder. This also blocks Section J (first run on
a clean machine), which needs a config directory that does not exist yet.

Round 5 closes two gaps a pure string-selection test could not catch: config
dir preparation must never read or copy the installed profile when the root is
overridden, so an "isolated" test root cannot silently inherit real user data;
and the Flutter side had no override at all, so a repo build's UI still read
the installed token and wrote its scratch workspace under the real home. This
file proves the read/write boundary with sentinel content in a fake HOME, not
just that a constant resolves to the right string.

Each case imports crews_server in its own subprocess: CONFIG_DIR and
everything derived from it (SESS_DIR, KEYS_STORE_FILE, ...) are computed once
at module import time, so the only reliable way to prove the environment
variable is honoured is a fresh interpreter per case. No case reads,
compares, copies, or modifies the real installed config; every HOME and
override path here is a temporary directory holding only synthetic content.
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

_PROBE = (
    "import sys; sys.path.insert(0, {root!r}); import crews_server as srv; "
    "print(srv.CONFIG_DIR)"
)

_DEFAULT_PATHS_PROBE = """
import json, sys
sys.path.insert(0, {root!r})
import crews_server as srv
print(json.dumps({{
    "config_dir": srv.CONFIG_DIR,
    "bridge_token_file": srv.BRIDGE_TOKEN_FILE,
    "keys_store_file": srv.KEYS_STORE_FILE,
    "sess_dir": srv.SESS_DIR,
    "free_chat_workspace_dir": srv.FREE_CHAT_WORKSPACE_DIR,
    "debug_log_file": srv.DEBUG_LOG_FILE,
}}))
"""

_ISOLATION_PROBE = """
import os, sys
sys.path.insert(0, {root!r})
import crews_server as srv
srv.prepare_config_dir()
srv.bridge_auth_token()
srv.save_json(srv.CONFIG_FILE, {{"schema": 1}})
srv.save_json(os.path.join(srv.SESS_DIR, "s1.json"), {{"id": "s1"}})
print(srv.CONFIG_DIR)
"""


def _config_dir_seen_by_subprocess(env_override):
    env = dict(os.environ)
    if env_override is None:
        env.pop("CREWS_CONFIG_DIR", None)
    else:
        env["CREWS_CONFIG_DIR"] = env_override
    done = subprocess.run(
        [sys.executable, "-c", _PROBE.format(root=ROOT)],
        capture_output=True,
        text=True,
        timeout=30,
        env=env,
    )
    assert done.returncode == 0, done.stderr
    return done.stdout.strip()


def _run_probe(script, env):
    done = subprocess.run(
        [sys.executable, "-c", script.format(root=ROOT)],
        capture_output=True,
        text=True,
        timeout=30,
        env=env,
    )
    assert done.returncode == 0, done.stderr
    return done.stdout.strip()


def _all_file_contents_under(root):
    contents = []
    for dirpath, _dirnames, filenames in os.walk(root):
        for name in filenames:
            path = os.path.join(dirpath, name)
            try:
                with open(path, encoding="utf-8", errors="replace") as handle:
                    contents.append(handle.read())
            except OSError:
                continue
    return contents


class ConfigDirOverride(unittest.TestCase):
    def test_the_override_is_honoured(self):
        with tempfile.TemporaryDirectory() as custom:
            seen = _config_dir_seen_by_subprocess(custom)
        self.assertEqual(seen, custom)

    def test_without_the_override_the_default_is_unchanged(self):
        seen = _config_dir_seen_by_subprocess(None)
        self.assertEqual(
            seen, os.path.expanduser("~/.config/crews")
        )

    def test_blank_override_behaves_as_absent(self):
        for blank in ("", "   ", "\t\n"):
            with self.subTest(blank=repr(blank)):
                seen = _config_dir_seen_by_subprocess(blank)
                self.assertEqual(
                    seen, os.path.expanduser("~/.config/crews")
                )

    def test_default_derived_paths_stay_under_home_config(self):
        env = dict(os.environ)
        env.pop("CREWS_CONFIG_DIR", None)
        with tempfile.TemporaryDirectory() as fake_home:
            env["HOME"] = fake_home
            out = _run_probe(_DEFAULT_PATHS_PROBE, env)
            paths = json.loads(out)
            expected_root = os.path.join(
                fake_home, ".config", "crews"
            )
            for key, value in paths.items():
                self.assertTrue(
                    value.startswith(expected_root),
                    f"{key} = {value!r} is not under {expected_root!r}",
                )

    def test_an_explicit_override_never_reads_or_copies_the_installed_profile(self):
        with tempfile.TemporaryDirectory() as sandbox:
            fake_home = os.path.join(sandbox, "home")
            os.makedirs(fake_home)

            current_default_dir = os.path.join(fake_home, ".config", "crews")
            os.makedirs(current_default_dir)
            current_sentinel_text = "CURRENT-INSTALLED-REAL-USER-DATA-DO-NOT-COPY"
            with open(
                os.path.join(current_default_dir, "current-sentinel.txt"),
                "w",
                encoding="utf-8",
            ) as handle:
                handle.write(current_sentinel_text)

            override_root = os.path.join(sandbox, "override-root")
            # Deliberately does not exist yet: preparation must create it.

            env = dict(os.environ)
            env["HOME"] = fake_home
            env["CREWS_CONFIG_DIR"] = override_root

            seen_config_dir = _run_probe(_ISOLATION_PROBE, env)
            self.assertEqual(seen_config_dir, override_root)

            # The real sentinel survives untouched.
            with open(
                os.path.join(current_default_dir, "current-sentinel.txt"),
                encoding="utf-8",
            ) as handle:
                self.assertEqual(handle.read(), current_sentinel_text)

            # All new output landed under the override root.
            self.assertTrue(os.path.isdir(override_root))
            self.assertTrue(
                os.path.isfile(os.path.join(override_root, "bridge-token"))
            )
            self.assertTrue(
                os.path.isfile(os.path.join(override_root, "config.json"))
            )
            self.assertTrue(
                os.path.isfile(
                    os.path.join(override_root, "sessions", "s1.json")
                )
            )

            # The sentinel's content was not copied into the isolated root.
            copied = _all_file_contents_under(override_root)
            self.assertFalse(
                any(current_sentinel_text in text for text in copied),
                "installed profile content leaked into the override root",
            )
            self.assertFalse(
                os.path.exists(os.path.join(override_root, "current-sentinel.txt"))
            )


if __name__ == "__main__":
    unittest.main()
