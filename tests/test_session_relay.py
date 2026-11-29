"""Relay Mode's pairing: /session/relay sets Architect and Builder together,
never one at a time.

Phase 1/2 of the Relay Mode plan (Crews - relay mode design.md): the role is
a property of the PAIR, not of either session independently, so there is
never a moment where a write leaves "two Architects" or "an Architect with
no Builder" on disk. Both sides are set (or cleared) in one call.
"""
import os
import shutil
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as server  # noqa: E402
import commands  # noqa: E402


class FakeHandler:
    def __init__(self):
        self.responses = []

    def _json(self, status, payload):
        self.responses.append((status, payload))

    @property
    def status(self):
        return self.responses[-1][0]

    @property
    def payload(self):
        return self.responses[-1][1]


class SessionRelayTests(unittest.TestCase):
    def setUp(self):
        self._dir = tempfile.mkdtemp()
        self._old_sess_dir = server.SESS_DIR
        self._old_debug = server.DEBUG_LOG_FILE
        server.SESS_DIR = self._dir
        server.DEBUG_LOG_FILE = os.path.join(self._dir, "debug.jsonl")

    def tearDown(self):
        server.SESS_DIR = self._old_sess_dir
        server.DEBUG_LOG_FILE = self._old_debug
        shutil.rmtree(self._dir, ignore_errors=True)

    def _session(self, session_id, title="chat"):
        server.save_session({"id": session_id, "title": title, "turns": []})

    def test_pairing_sets_both_sides_in_one_call(self):
        self._session("claude-1")
        self._session("codex-1")
        handler = FakeHandler()
        commands._session_relay(
            handler,
            None,
            {"architect_session_id": "claude-1", "builder_session_id": "codex-1"},
        )
        self.assertEqual(handler.status, 200)
        architect = server.load_session("claude-1")
        builder = server.load_session("codex-1")
        self.assertEqual(architect["relay_role"], "architect")
        self.assertEqual(architect["relay_partner_session_id"], "codex-1")
        self.assertEqual(builder["relay_role"], "builder")
        self.assertEqual(builder["relay_partner_session_id"], "claude-1")

    def test_unpairing_clears_both_sides(self):
        self._session("claude-1")
        self._session("codex-1")
        handler = FakeHandler()
        commands._session_relay(
            handler,
            None,
            {"architect_session_id": "claude-1", "builder_session_id": "codex-1"},
        )
        handler2 = FakeHandler()
        commands._session_relay(handler2, None, {"unpair_session_id": "claude-1"})
        self.assertEqual(handler2.status, 200)
        architect = server.load_session("claude-1")
        builder = server.load_session("codex-1")
        self.assertEqual(architect["relay_role"], "")
        self.assertEqual(architect["relay_partner_session_id"], "")
        self.assertEqual(builder["relay_role"], "", "unpairing one side left the other still paired")
        self.assertEqual(builder["relay_partner_session_id"], "")

    def test_a_session_cannot_be_paired_with_itself(self):
        self._session("only-one")
        handler = FakeHandler()
        commands._session_relay(
            handler,
            None,
            {"architect_session_id": "only-one", "builder_session_id": "only-one"},
        )
        self.assertEqual(handler.status, 400)

    def test_missing_either_id_is_rejected(self):
        self._session("claude-1")
        for request in (
            {"architect_session_id": "claude-1"},
            {"builder_session_id": "claude-1"},
            {},
        ):
            handler = FakeHandler()
            commands._session_relay(handler, None, request)
            self.assertEqual(handler.status, 400, msg=repr(request))

    def test_a_stale_turn_checkpoint_cannot_silently_unpair_the_session(self):
        # The exact bug already fixed for the queue: a turn loads the session
        # once and checkpoints that stale copy periodically. Pairing must
        # survive a checkpoint that started before the pairing existed.
        self._session("claude-1")
        self._session("codex-1")
        stale = server.load_session("claude-1")  # loaded BEFORE pairing
        commands._session_relay(
            FakeHandler(),
            None,
            {"architect_session_id": "claude-1", "builder_session_id": "codex-1"},
        )
        stale["turns"].append({"prompt": "work", "status": "completed"})
        server.save_session(stale)  # the turn's own unprotected checkpoint
        architect = server.load_session("claude-1")
        self.assertEqual(architect["relay_role"], "architect")
        self.assertEqual(architect["relay_partner_session_id"], "codex-1")
        self.assertEqual(len(architect["turns"]), 1, "the turn's own work was lost")


class SessionRelayForwardedTests(unittest.TestCase):
    """2026-09-11: _relayForwardedKeys lived only in the Flutter client's
    memory. Every GUI restart wiped it, and auto-forward mode resent the
    last finished reply as if it were new -- a real duplicate turn on the
    partner, once cascading into an actual desktop app window launching
    unprompted. /session/relay-forwarded persists the mark per session so a
    restart can't forget it.
    """

    def setUp(self):
        self._dir = tempfile.mkdtemp()
        self._old_sess_dir = server.SESS_DIR
        self._old_debug = server.DEBUG_LOG_FILE
        server.SESS_DIR = self._dir
        server.DEBUG_LOG_FILE = os.path.join(self._dir, "debug.jsonl")

    def tearDown(self):
        server.SESS_DIR = self._old_sess_dir
        server.DEBUG_LOG_FILE = self._old_debug
        shutil.rmtree(self._dir, ignore_errors=True)

    def _session(self, session_id, title="chat"):
        server.save_session({"id": session_id, "title": title, "turns": []})

    def test_marks_the_key_on_the_session(self):
        self._session("claude-1")
        handler = FakeHandler()
        commands._session_relay_forwarded(
            handler, None, {"session_id": "claude-1", "key": "claude-1:complete:14"}
        )
        self.assertEqual(handler.status, 200)
        session = server.load_session("claude-1")
        self.assertEqual(session["relay_last_forwarded_key"], "claude-1:complete:14")

    def test_missing_session_id_is_rejected(self):
        handler = FakeHandler()
        commands._session_relay_forwarded(handler, None, {"key": "x:complete:1"})
        self.assertEqual(handler.status, 400)

    def test_missing_key_is_rejected(self):
        self._session("claude-1")
        handler = FakeHandler()
        commands._session_relay_forwarded(
            handler, None, {"session_id": "claude-1"}
        )
        self.assertEqual(handler.status, 400)

    def test_a_stale_turn_checkpoint_cannot_silently_erase_the_mark(self):
        # The same shape as relay_role's own protection: a turn loads the
        # session once and checkpoints that stale copy periodically. The
        # forwarded mark must survive a checkpoint that started before it
        # was set -- otherwise the very next checkpoint reverts the mark
        # this endpoint exists to make durable, reproducing the bug.
        self._session("claude-1")
        stale = server.load_session("claude-1")  # loaded BEFORE the mark
        commands._session_relay_forwarded(
            FakeHandler(),
            None,
            {"session_id": "claude-1", "key": "claude-1:complete:14"},
        )
        stale["turns"].append({"prompt": "work", "status": "completed"})
        server.save_session(stale)  # the turn's own unprotected checkpoint
        session = server.load_session("claude-1")
        self.assertEqual(
            session["relay_last_forwarded_key"], "claude-1:complete:14"
        )
        self.assertEqual(len(session["turns"]), 1, "the turn's own work was lost")

    def test_the_mark_reaches_the_client_through_session_event_payload(self):
        # The write alone is not enough -- the field also has to be in the
        # allowlist session_event_payload builds, or the client (which reads
        # session.relayLastForwardedKey off /sessions) never sees it.
        self._session("claude-1")
        commands._session_relay_forwarded(
            FakeHandler(),
            None,
            {"session_id": "claude-1", "key": "claude-1:complete:14"},
        )
        session = server.load_session("claude-1")
        payload = server.session_event_payload(session)
        self.assertEqual(payload["relay_last_forwarded_key"], "claude-1:complete:14")


if __name__ == "__main__":
    unittest.main()
