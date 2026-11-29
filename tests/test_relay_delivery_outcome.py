"""BUILD 57: the real /send admission-response boundary a keyed Relay
caller depends on to tell admitted from pending (busy) from failed --
never inferred from the request merely returning, and never confused
with each other by a shared generic message type.

Uses the SAME lightweight direct-handler-invocation pattern
tests/test_crews_server.py's TurnClaimContractTests already
establishes (a real server.Handler, real locked_sessions()/ACTIVE_TURNS,
real disk persistence under a temp SESS_DIR) rather than a fake
in-memory admission map -- the actual production boundary this build's
Dart-side outcome types must agree with.
"""
import io
import json
import socket
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = str(Path(__file__).resolve().parents[1])
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import crews_server as server  # noqa: E402


def _deny_network_connect(*_args, **_kwargs):
    """Boundary correction (2026-09-17): the admission test below stubs
    `run_turn` so a real agent process/HTTP call never happens -- but a
    future change that bypasses that stub must fail FAST and loud, never
    hang blocked in a real socket connect() the way this test's own
    previous, unstubbed version did (six-plus minutes in
    `urllib.request.urlopen()` against a real Ollama endpoint, terminated
    only by hand). This sentinel makes that escape an immediate, clear
    RuntimeError instead."""
    raise RuntimeError(
        "test_relay_delivery_outcome: a real network connection was "
        "attempted -- this boundary oracle must never contact a "
        "provider or installed service"
    )


class RelayDeliveryOutcomeBoundaryTests(unittest.TestCase):
    SESSION_ID = "relay-outcome-target"

    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        root = Path(self._tempdir.name)
        self.sessions = root / "sessions"
        self.sessions.mkdir()
        self.cwd = root / "proj"
        self.cwd.mkdir()
        self._old_sess_dir = server.SESS_DIR
        self._old_config = server.CONFIG_FILE
        server.SESS_DIR = str(self.sessions)
        server.CONFIG_FILE = str(root / "config.json")
        self._session_path = self.sessions / f"{self.SESSION_ID}.json"
        self._write_session([])
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)

    def tearDown(self):
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)
        server.SESS_DIR = self._old_sess_dir
        server.CONFIG_FILE = self._old_config
        self._tempdir.cleanup()

    def _write_session(self, turns):
        self._session_path.write_text(
            json.dumps(
                {
                    "id": self.SESSION_ID,
                    "agent": "ollama",
                    "backend": {"model": "Default"},
                    "cwd": str(self.cwd),
                    "turns": turns,
                }
            ),
            encoding="utf-8",
        )

    def _disk_turns(self):
        return json.loads(self._session_path.read_text(encoding="utf-8")).get(
            "turns"
        ) or []

    def _post_send(self, body):
        handler = object.__new__(server.Handler)
        raw = json.dumps(body).encode("utf-8")
        handler.path = "/send"
        handler.headers = {"Content-Length": str(len(raw))}
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()
        handler.send_response = lambda *a, **k: None
        handler.send_header = lambda *a, **k: None
        handler.end_headers = lambda *a, **k: None
        handler._deny_foreign_origin = lambda: False
        handler._deny_unauthorized = lambda parsed: False
        handler._cors = lambda: None
        handler._json = lambda status, payload: None
        handler.do_POST()
        return handler.wfile.getvalue().decode("utf-8")

    @staticmethod
    def _events(output):
        events = []
        for line in output.splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                events.append(json.loads(line))
            except ValueError:
                continue
        return events

    def test_busy_target_emits_a_distinct_busy_type_never_the_generic_error_type(
        self,
    ):
        """BUILD 57: a keyed caller must be able to tell "queue and retry
        later" apart from "the request/stream/transport itself failed"
        without guessing from message text -- the wire type itself must
        differ."""
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS[self.SESSION_ID] = server.TurnControl()

        output = self._post_send(
            {
                "session_id": self.SESSION_ID,
                "message": "hi",
                "handoff_admission_key": "busy-key-1",
            }
        )
        events = self._events(output)

        self.assertIn("already has an active turn", output)
        busy_events = [e for e in events if e.get("type") == "busy"]
        error_events = [e for e in events if e.get("type") == "error"]
        self.assertEqual(
            len(busy_events),
            1,
            f"expected exactly one busy event, got: {events}",
        )
        self.assertEqual(
            error_events,
            [],
            "a busy target must never be reported as the generic error type",
        )
        self.assertEqual(self._disk_turns(), [], "a busy target admits nothing")

    def test_ordinary_unkeyed_busy_target_still_uses_the_busy_type(self):
        """The type distinction is not Relay-specific plumbing bolted onto
        only keyed calls -- an ordinary send hitting a genuinely busy
        session gets the same honest busy type."""
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS[self.SESSION_ID] = server.TurnControl()

        output = self._post_send({"session_id": self.SESSION_ID, "message": "hi"})
        events = self._events(output)

        self.assertTrue(
            any(e.get("type") == "busy" for e in events),
            f"expected a busy event, got: {events}",
        )

    def test_keyed_send_emits_an_admission_event_and_a_retried_key_is_the_idempotent_duplicate(
        self,
    ):
        """The real admission signal a keyed caller must actually see, and
        the real backend authority (behavior 8): a retry under the same
        key is success once the existing admitted turn is found, and must
        never append a second turn.

        Boundary correction (2026-09-17): this session's agent is
        "ollama", so the real, unstubbed `do_POST()` reached
        `run_turn()` -> `stream_local_tool_agent()` -> a real HTTP call
        against a real (here, absent) Ollama endpoint, hanging in
        `urllib.request.urlopen()` for the full test-runner timeout. The
        admission/persistence/idempotency contract this test proves lives
        entirely BEFORE that call -- `run_turn()` is the narrow,
        backend-agnostic production seam between the two, so stubbing
        exactly that (never a source-shape assertion, never a fake
        in-memory admission map) keeps every real `Handler.do_POST()`,
        admission-key lookup, session-persistence and admission-event
        code path exercised for real, while the turn's own execution
        finishes immediately with no network. `_deny_network_connect`
        turns any future escape around this stub into an immediate,
        loud failure instead of a multi-minute hang."""
        key = "kickoff-key-1"

        def _stub_run_turn(session, user_text, requested_model, emit, control):
            return "ok", requested_model or "Default"

        with (
            patch.object(server, "run_turn", side_effect=_stub_run_turn),
            patch.object(socket.socket, "connect", _deny_network_connect),
        ):
            first_output = self._post_send(
                {
                    "session_id": self.SESSION_ID,
                    "message": "Start 1",
                    "handoff_admission_key": key,
                }
            )
            first_events = self._events(first_output)
            first_admissions = [
                e for e in first_events if e.get("type") == "admission"
            ]
            self.assertEqual(len(first_admissions), 1, first_events)
            self.assertFalse(first_admissions[0].get("already_admitted"))
            self.assertEqual(
                len(self._disk_turns()),
                1,
                "exactly one turn actually admitted",
            )
            admitted_turn_id = self._disk_turns()[0]["id"]

            # Clear the ACTIVE_TURNS claim the first call left behind,
            # exactly as a real turn finishing (or a genuinely lost
            # response, with the backend process still alive) would --
            # the retry below must be recognized via the KEY, not by
            # there happening to be no other claim in the way.
            with server.ACTIVE_LOCK:
                server.ACTIVE_TURNS.pop(self.SESSION_ID, None)

            retry_output = self._post_send(
                {
                    "session_id": self.SESSION_ID,
                    "message": "Start 1",
                    "handoff_admission_key": key,
                }
            )
            retry_events = self._events(retry_output)
            retry_admissions = [
                e for e in retry_events if e.get("type") == "admission"
            ]
            self.assertEqual(len(retry_admissions), 1, retry_events)
            self.assertTrue(
                retry_admissions[0].get("already_admitted"),
                "a retried key must report the idempotent duplicate response",
            )
            self.assertEqual(
                retry_admissions[0].get("admission_id"), admitted_turn_id
            )
            self.assertEqual(
                len(self._disk_turns()),
                1,
                "the retry must never append a second turn for the same key",
            )


if __name__ == "__main__":
    unittest.main()
