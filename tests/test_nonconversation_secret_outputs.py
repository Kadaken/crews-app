"""BUILD 14 (I2): the two remaining Crews-owned non-conversation persistence
boundaries outside the approved known-credential guarantee.

1. start_connector_auth() used to redirect a subprocess's combined
   stdout/stderr straight to an Crews-owned log file. Any saved key,
   credential-labelled environment value, bridge token, credential-shaped
   value, or full home path the auth subprocess printed was written
   verbatim.
2. sync_native_title_from_session() and gemini_native_titles() wrote
   GEMINI_TITLE_CACHE_FILE through raw save_json(), so a conversation-
   derived or CLI-printed title could persist a known credential.

Every wait here is bounded and tied to the exact drain thread this test
itself constructs -- never a poll loop, never a search for a command line.
"""
import json
import os
import re
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402


class _FakeProcess:
    """subprocess.Popen's return value when stdout is a real file handle
    (the pre-BUILD-14 shape) -- start_connector_auth() only ever reads
    .pid off this."""

    def __init__(self, pid):
        self.pid = pid


class _FakePipedProcess:
    """subprocess.Popen's return value when stdout=subprocess.PIPE (the
    BUILD-14 shape): .stdout is the stream the drain thread reads."""

    def __init__(self, lines, pid):
        self.pid = pid
        self._lines = iter(lines)
        self.stdout = self

    def __iter__(self):
        return self

    def __next__(self):
        return next(self._lines)

    def close(self):
        pass


def _make_smart_fake_popen(lines, pid=987654):
    """One fake Popen that behaves like a real child under EITHER
    implementation, so the same test exercises whichever code is actually
    running instead of only the one the test author had in mind.

    Before BUILD 14, start_connector_auth() passed stdout=<an open file
    handle> and relied on the CHILD PROCESS to write into it -- a mocked-out
    Popen that never touches that handle proves nothing (the old code's own
    logic never wrote to the file itself). This fake detects that shape and
    writes+flushes the synthetic lines directly into the supplied handle,
    synchronously, so the file is fully populated by the time Popen (and
    therefore start_connector_auth) returns, exactly like a real child that
    exits immediately would leave it.

    After BUILD 14, stdout is subprocess.PIPE; this fake returns a process
    whose own .stdout stream yields the lines for the real drain thread to
    read and scrub.
    """

    def _fake_popen(*args, **kwargs):
        stdout_target = kwargs.get("stdout")
        if stdout_target is server.subprocess.PIPE:
            return _FakePipedProcess(lines, pid=pid)
        for line in lines:
            stdout_target.write(line)
        stdout_target.flush()
        return _FakeProcess(pid=pid)

    return _fake_popen


class NonConversationSecretOutputTests(unittest.TestCase):
    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        self.addCleanup(self._tempdir.cleanup)
        root = Path(self._tempdir.name)
        self.config_dir = root / "config"
        self.config_dir.mkdir()

        self._saved_globals = {
            "CONFIG_DIR": server.CONFIG_DIR,
            "GEMINI_TITLE_CACHE_FILE": server.GEMINI_TITLE_CACHE_FILE,
            "KEYS_STORE_FILE": server.KEYS_STORE_FILE,
            "BRIDGE_TOKEN_FILE": server.BRIDGE_TOKEN_FILE,
            "QWEN_SETTINGS_FILE": server.QWEN_SETTINGS_FILE,
        }
        self._saved_bridge_auth_token = server._BRIDGE_AUTH_TOKEN

        server.CONFIG_DIR = str(self.config_dir)
        server.GEMINI_TITLE_CACHE_FILE = str(self.config_dir / "gemini-titles.json")
        server.KEYS_STORE_FILE = str(self.config_dir / "keys.json")
        server.BRIDGE_TOKEN_FILE = str(self.config_dir / "bridge-token-unused")
        server.QWEN_SETTINGS_FILE = str(self.config_dir / "qwen-settings.json")
        server._BRIDGE_AUTH_TOKEN = "bridge-token-synthetic-nonconv-321"

        server.save_json(
            server.QWEN_SETTINGS_FILE, {"mcpServers": {"supabase": {}}}
        )
        server.save_json(
            server.KEYS_STORE_FILE,
            {
                "schema": 1,
                "keys": [
                    {
                        "service": "Example",
                        "name": "Saved",
                        "value": "saved-key-nonpattern-654",
                    }
                ],
            },
        )

        self._had_env = "CREWS_TEST_API_KEY" in os.environ
        self._previous_env = os.environ.get("CREWS_TEST_API_KEY")
        os.environ["CREWS_TEST_API_KEY"] = "env-loaded-secret-nonconv-456"

    def tearDown(self):
        for name, value in self._saved_globals.items():
            setattr(server, name, value)
        server._BRIDGE_AUTH_TOKEN = self._saved_bridge_auth_token
        if self._had_env:
            os.environ["CREWS_TEST_API_KEY"] = self._previous_env
        else:
            os.environ.pop("CREWS_TEST_API_KEY", None)

    # -- start_connector_auth() -----------------------------------------

    def _run_connector_auth(self, fake_popen):
        """Calls the real start_connector_auth() boundary. Any drain thread
        the call happens to create is captured and joined with a bounded
        timeout before returning -- but a MISSING thread (the pre-BUILD-14
        shape) is not itself a failure here; whether draining happened at
        all is for the caller's own assertions on the actual log content to
        decide, not this helper."""
        created_threads = []
        real_thread_cls = server.threading.Thread

        class CapturingThread(real_thread_cls):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, **kwargs)
                created_threads.append(self)

        with mock.patch.object(server.subprocess, "Popen", fake_popen):
            with mock.patch.object(server.threading, "Thread", CapturingThread):
                result = server.start_connector_auth("supabase")

        for thread in created_threads:
            thread.join(timeout=5)
            self.assertFalse(thread.is_alive(), "drain thread did not finish in time")
        return result

    def test_connector_auth_log_scrubs_every_known_leak_shape(self):
        credential = "saved-key-nonpattern-654"
        env_secret = "env-loaded-secret-nonconv-456"
        bridge_token = "bridge-token-synthetic-nonconv-321"
        shaped_secret = "sk-realisticlookingtoken1234567890"
        fake_popen = _make_smart_fake_popen(
            [
                "ordinary line one\n",
                f"saved key leaked: {credential}\n",
                f"env secret leaked: {env_secret}\n",
                f"bridge token leaked: {bridge_token}\n",
                f"shaped secret leaked: {shaped_secret}\n",
                "path leaked: /home/alice/private/notes.txt\n",
                "ordinary line two\n",
            ]
        )

        result = self._run_connector_auth(fake_popen)

        self.assertEqual(
            result, {"connector": "supabase", "pid": 987654, "log": result["log"]}
        )
        log_path = result["log"]
        self.assertTrue(os.path.isfile(log_path))
        with open(log_path, encoding="utf-8") as handle:
            log_text = handle.read()

        # This is the real regression oracle: read from the actual log the
        # production function returned. Against the pre-BUILD-14
        # implementation the smart fake above writes these lines straight
        # into the real file handle start_connector_auth() opened, so this
        # assertion fails here, on the raw secret actually being present --
        # not on any assumption about threads or implementation shape.
        for leaked in (credential, env_secret, bridge_token, shaped_secret):
            self.assertNotIn(leaked, log_text, leaked)
        self.assertNotIn("/home/alice", log_text)
        self.assertIn("<redacted>", log_text)
        self.assertIn("~/private/notes.txt", log_text)
        self.assertIn("ordinary line one", log_text)
        self.assertIn("ordinary line two", log_text)

        if os.name != "nt":
            self.assertEqual(os.stat(log_path).st_mode & 0o777, 0o600)

    def test_connector_auth_returns_promptly_with_the_same_payload_shape(self):
        fake_popen = _make_smart_fake_popen(["quiet auth\n"])
        result = self._run_connector_auth(fake_popen)
        self.assertEqual(set(result.keys()), {"connector", "pid", "log"})
        self.assertEqual(result["connector"], "supabase")
        self.assertEqual(result["pid"], 987654)

    def test_connector_auth_returns_while_the_drain_is_still_genuinely_blocked(self):
        """Proves start_connector_auth() does not wait for draining to
        finish: the fake child's stream blocks mid-read behind a real
        threading.Event, and every wait here is tied to that exact event or
        the exact captured thread -- never a sleep, a poll, or a search for
        a command line."""
        release_event = threading.Event()
        reached_block = threading.Event()

        class BlockingStream:
            def __init__(self):
                self._lines = iter(["first line\n"])
                self._closed = False

            def __iter__(self):
                return self

            def __next__(self):
                try:
                    return next(self._lines)
                except StopIteration:
                    reached_block.set()
                    if not release_event.wait(timeout=5):
                        raise AssertionError(
                            "release_event was never set -- test bug, not a hang"
                        )
                    raise

            def close(self):
                self._closed = True

        class BlockingProcess:
            def __init__(self):
                self.pid = 424242
                self.stdout = BlockingStream()

        def fake_popen(*args, **kwargs):
            self.assertIs(
                kwargs.get("stdout"),
                server.subprocess.PIPE,
                "expected the piped implementation for this oracle",
            )
            return BlockingProcess()

        created_threads = []
        real_thread_cls = server.threading.Thread

        class CapturingThread(real_thread_cls):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, **kwargs)
                created_threads.append(self)

        with mock.patch.object(server.subprocess, "Popen", fake_popen):
            with mock.patch.object(server.threading, "Thread", CapturingThread):
                result = server.start_connector_auth("supabase")

        # start_connector_auth() has already returned above. Prove the
        # drain genuinely reached its blocking read -- a deterministic
        # signal the fake sets from inside the thread itself, not a race.
        self.assertTrue(
            reached_block.wait(timeout=5), "drain never reached the blocking read"
        )
        self.assertEqual(result["pid"], 424242)
        self.assertEqual(len(created_threads), 1)
        self.assertTrue(
            created_threads[0].is_alive(),
            "the drain thread ended before being released -- it did not "
            "actually block on the still-open stream",
        )

        release_event.set()
        created_threads[0].join(timeout=5)
        self.assertFalse(
            created_threads[0].is_alive(), "drain thread did not finish after release"
        )

    # -- Gemini title cache -----------------------------------------------

    def test_sync_native_title_from_session_redacts_the_cached_gemini_title(self):
        credential = "saved-key-nonpattern-654"
        session = {
            "id": "chat-1",
            "agent": "gemini",
            "title": f"chat about {credential}",
            "source_session_id": "native-gem-1",
            "backend": {},
            "turns": [],
        }
        original_snapshot = json.dumps(session)

        changed = server.sync_native_title_from_session(session)

        self.assertTrue(changed)
        self.assertEqual(json.dumps(session), original_snapshot, "session was mutated")

        with open(server.GEMINI_TITLE_CACHE_FILE, encoding="utf-8") as handle:
            cache_text = handle.read()
        self.assertNotIn(credential, cache_text)
        self.assertIn("<redacted>", cache_text)

    def test_gemini_native_titles_redacts_the_cache_but_returns_the_real_title(self):
        credential = "saved-key-nonpattern-654"
        listing = (
            f"1. Session about {credential} (2 hours ago) "
            "[12345678-1234-1234-1234-123456789012]\n"
        )
        fake_result = mock.Mock(stdout=listing, returncode=0)

        with mock.patch.object(server.subprocess, "run", return_value=fake_result):
            titles = server.gemini_native_titles()

        # Live/returned data may keep the real value -- only the disk cache
        # is scrubbed.
        self.assertIn(
            credential,
            titles.get("12345678-1234-1234-1234-123456789012", ""),
        )

        with open(server.GEMINI_TITLE_CACHE_FILE, encoding="utf-8") as handle:
            cache_text = handle.read()
        self.assertNotIn(credential, cache_text)
        self.assertIn("<redacted>", cache_text)


if __name__ == "__main__":
    unittest.main()
