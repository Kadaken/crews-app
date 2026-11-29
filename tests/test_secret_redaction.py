"""Secrets must never reach debug.jsonl verbatim.

append_debug_event() copied every caller-supplied field into the JSON line
unchanged, so an exception or nested diagnostic carrying an API key,
authorization header, bridge token, or saved-key value was persisted as
plain text. This is I2 — redaction belongs at the append boundary, since
that is the only point every caller (turns, startup, update checks,
background jobs, downloads, command handlers) is forced through.
"""
import io
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


class SecretRedaction(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)

        self._orig_debug_log = srv.DEBUG_LOG_FILE
        self._orig_keys_store = srv.KEYS_STORE_FILE
        self._orig_bridge_token_file = srv.BRIDGE_TOKEN_FILE
        self._orig_bridge_auth_token = srv._BRIDGE_AUTH_TOKEN

        srv.DEBUG_LOG_FILE = os.path.join(self._tmp.name, "debug.jsonl")
        srv.KEYS_STORE_FILE = os.path.join(self._tmp.name, "keys.json")
        srv.BRIDGE_TOKEN_FILE = os.path.join(self._tmp.name, "bridge-token")
        srv._BRIDGE_AUTH_TOKEN = None

        self.addCleanup(self._restore)

        # Per-name original state (whether it existed, and its exact value),
        # captured only on the first override of that name -- a test process
        # shares its environment with every other test, so cleanup must put
        # it back byte-for-byte rather than just delete what we added.
        self._env_saved = {}

    def _restore(self):
        srv.DEBUG_LOG_FILE = self._orig_debug_log
        srv.KEYS_STORE_FILE = self._orig_keys_store
        srv.BRIDGE_TOKEN_FILE = self._orig_bridge_token_file
        srv._BRIDGE_AUTH_TOKEN = self._orig_bridge_auth_token
        for name, (existed, value) in self._env_saved.items():
            if existed:
                os.environ[name] = value
            else:
                os.environ.pop(name, None)

    def _set_env(self, name, value):
        if name not in self._env_saved:
            self._env_saved[name] = (name in os.environ, os.environ.get(name))
        os.environ[name] = value

    def _write_keys_store(self, entries):
        with open(srv.KEYS_STORE_FILE, "w", encoding="utf-8") as handle:
            json.dump({"schema": 1, "keys": entries}, handle)

    def _last_debug_line(self):
        with open(srv.DEBUG_LOG_FILE, encoding="utf-8") as handle:
            lines = [line for line in handle.read().splitlines() if line.strip()]
        self.assertTrue(lines, "no debug event was written")
        return json.loads(lines[-1])

    def test_an_environment_secret_embedded_in_an_error_string_is_redacted(self):
        self._set_env("OPENAI_API_KEY", "sk-test-synthetic-0001")
        srv.append_debug_event(
            "turn_error",
            error="request failed: sk-test-synthetic-0001 was rejected",
        )
        record = self._last_debug_line()
        self.assertNotIn("sk-test-synthetic-0001", record["error"])
        self.assertIn("<redacted>", record["error"])

    def test_a_saved_key_embedded_in_a_nested_diagnostic_is_redacted(self):
        self._write_keys_store(
            [{"service": "OpenAI", "name": "Prod", "value": "saved-secret-xyz"}]
        )
        srv.append_debug_event(
            "startup_check",
            detail={"nested": ["context: saved-secret-xyz appeared here"]},
        )
        record = self._last_debug_line()
        flattened = json.dumps(record["detail"])
        self.assertNotIn("saved-secret-xyz", flattened)
        self.assertIn("<redacted>", flattened)

    def test_the_active_bridge_token_embedded_in_a_detail_string_is_redacted(self):
        srv._BRIDGE_AUTH_TOKEN = "bridge-token-synthetic-999"
        srv.append_debug_event(
            "bridge_error", detail="auth failed for bridge-token-synthetic-999"
        )
        record = self._last_debug_line()
        self.assertNotIn("bridge-token-synthetic-999", record["detail"])
        self.assertIn("<redacted>", record["detail"])

    def test_credential_labelled_keys_are_redacted_even_without_a_known_literal(self):
        srv.append_debug_event(
            "config_dump",
            authorization="Bearer unknown-not-in-any-store",
            api_key="also-unknown",
            access_token="also-unknown-2",
            password="also-unknown-3",
            secret="also-unknown-4",
        )
        record = self._last_debug_line()
        for key in ("authorization", "api_key", "access_token", "password", "secret"):
            self.assertEqual(record[key], "<redacted>")

    def test_camel_case_credential_labelled_keys_are_redacted_too(self):
        # BUILD 19: accessToken/apiKey/refreshToken/clientSecret must be
        # recognized exactly like their snake_case equivalents, without
        # reviving an arbitrary substring match that would also catch
        # TOKENIZERS_PARALLELISM.
        srv.append_debug_event(
            "config_dump",
            accessToken="also-unknown-5",
            apiKey="also-unknown-6",
            refreshToken="also-unknown-7",
            clientSecret="also-unknown-8",
        )
        record = self._last_debug_line()
        for key in ("accessToken", "apiKey", "refreshToken", "clientSecret"):
            self.assertEqual(record[key], "<redacted>")

    def test_known_secret_shape_and_home_path_are_scrubbed_in_the_same_event(self):
        # I3: a loaded environment secret, an UNloaded common credential
        # shape, and a full home-directory path can all appear in one error
        # string at once -- all three must go, and the honest markers must
        # survive so the record still reads as redacted, not garbled.
        self._set_env("OPENAI_API_KEY", "sk-test-synthetic-0002")
        srv.append_debug_event(
            "turn_error",
            error=(
                "loaded key sk-test-synthetic-0002, unloaded token "
                "ghp_unloadedtoken1234567890 at /home/alice/private/input.txt"
            ),
        )
        record = self._last_debug_line()
        self.assertNotIn("sk-test-synthetic-0002", record["error"])
        self.assertNotIn("ghp_unloadedtoken1234567890", record["error"])
        self.assertNotIn("/home/alice", record["error"])
        self.assertIn("<redacted>", record["error"])
        self.assertIn("~/private/input.txt", record["error"])

    def test_json_response_scrubs_only_the_error_key_not_ordinary_data(self):
        # I3 outward boundary: an HTTP JSON response must never carry a
        # secret or a full home path in an "error" field, but ordinary
        # authenticated data -- the /keys screen's saved values -- must
        # reach the UI unchanged even when it happens to contain the same
        # text.
        handler = object.__new__(srv.Handler)
        handler.wfile = io.BytesIO()
        handler.send_response = lambda *a, **k: None
        handler.send_header = lambda *a, **k: None
        handler.end_headers = lambda *a, **k: None
        handler._cors = lambda: None

        self._set_env("OPENAI_API_KEY", "sk-test-synthetic-0003")
        handler._json(
            200,
            {
                "ok": False,
                "error": "failed with sk-test-synthetic-0003 at /home/alice/x",
                "keys": [
                    {
                        "service": "OpenAI",
                        "name": "Prod",
                        "value": "sk-test-synthetic-0003",
                    }
                ],
            },
        )
        body = json.loads(handler.wfile.getvalue().decode("utf-8"))
        self.assertNotIn("sk-test-synthetic-0003", body["error"])
        self.assertIn("<redacted>", body["error"])
        self.assertNotIn("/home/alice", body["error"])
        self.assertEqual(body["keys"][0]["value"], "sk-test-synthetic-0003")

    def test_ordinary_diagnostic_fields_and_nested_shape_are_unchanged(self):
        srv.append_debug_event(
            "turn_done",
            model="gpt-5.6-sol",
            duration_ms=1234,
            ok=True,
            note=None,
            files=["a.py", "b.py"],
            counts={"passed": 5, "failed": 0},
        )
        record = self._last_debug_line()
        self.assertEqual(record["model"], "gpt-5.6-sol")
        self.assertEqual(record["duration_ms"], 1234)
        self.assertTrue(record["ok"])
        self.assertIsNone(record["note"])
        self.assertEqual(record["files"], ["a.py", "b.py"])
        self.assertEqual(record["counts"], {"passed": 5, "failed": 0})
        self.assertEqual(record["event"], "turn_done")
        self.assertIn("time", record)


if __name__ == "__main__":
    unittest.main()
