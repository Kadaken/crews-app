"""The stale-checkpoint bug class, three more times.

Same shape already fixed for the queue (test_queue_is_sent_once.py) and for
Relay pairing (test_session_relay.py): a turn loads a session once and
checkpoints that same stale in-memory copy for as long as it runs. Any field
an endpoint changes DURING that turn, without being told authoritative, gets
silently reverted the next time the stale copy is saved.

2026-09-10 audit (`Crews - reliability audit findings.md`) found three more
places with exactly this shape and no protection at all:

1. /session/update -- switching model/effort mid-turn.
3. /session/reset-context -- "New chat" silently reviving the old context.
6. /session/import -- pinning/unpinning a discovered session.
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


class StaleCheckpointProtectionTests(unittest.TestCase):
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

    def _session(self, session_id, **fields):
        record = {"id": session_id, "title": session_id, "turns": [], "agent": "codex"}
        record.update(fields)
        server.save_session(record)
        return record

    # --- #1: model/effort mid-turn -----------------------------------

    def test_a_stale_turn_checkpoint_cannot_revert_a_model_change(self):
        self._session("s1", backend={"model": "old-model"})
        stale = server.load_session("s1")  # loaded BEFORE the model change
        server.ui_update_session("s1", model="new-model")
        stale["turns"].append({"prompt": "work", "status": "completed"})
        server.save_session(stale)  # the turn's own unprotected checkpoint
        current = server.load_session("s1")
        self.assertEqual(current["backend"]["model"], "new-model")
        self.assertEqual(len(current["turns"]), 1, "the turn's own work was lost")

    def test_a_stale_turn_checkpoint_cannot_revert_an_effort_change(self):
        self._session("s1", backend={"model": "m", "effort": "low"})
        stale = server.load_session("s1")
        server.ui_update_session("s1", effort="high")
        server.save_session(stale)
        current = server.load_session("s1")
        self.assertEqual(current["backend"]["effort"], "high")

    def test_changing_only_model_does_not_expose_effort_to_the_same_race(self):
        # The other field (untouched by this call) must still be protected
        # against a DIFFERENT concurrent stale write, not just left alone.
        self._session("s1", backend={"model": "old-model", "effort": "low"})
        stale = server.load_session("s1")
        server.ui_update_session("s1", model="new-model")
        # Simulate effort changing out-of-band on disk after `stale` was
        # loaded but before its own (unrelated) checkpoint lands.
        again = server.load_session("s1")
        again["backend"]["effort"] = "high"
        server.save_session(again, authoritative_fields=("backend.effort",))
        server.save_session(stale)  # stale's own checkpoint, knows nothing of either change
        current = server.load_session("s1")
        self.assertEqual(current["backend"]["model"], "new-model")
        self.assertEqual(current["backend"]["effort"], "high", "an unrelated concurrent change was reverted")

    # --- #3: reset-context ---------------------------------------------

    def test_a_stale_turn_checkpoint_cannot_revive_the_old_context_after_reset(self):
        self._session(
            "s1",
            backend={"session_id": "old-native-id", "thread_id": "old-thread"},
            context={"compact_count": 2, "old_context_data": "should be gone"},
            native_thread_owned=True,
            native_cwd="/old/cwd",
        )
        stale = server.load_session("s1")  # loaded BEFORE the reset
        handler = FakeHandler()
        commands._reset_context(handler, None, {"session_id": "s1"})
        self.assertEqual(handler.status, 200)
        stale["turns"].append({"prompt": "work", "status": "completed"})
        server.save_session(stale)  # the turn's own unprotected checkpoint
        current = server.load_session("s1")
        self.assertNotIn("old_context_data", current.get("context", {}))
        self.assertNotIn("session_id", current.get("backend", {}))
        self.assertNotIn("thread_id", current.get("backend", {}))
        self.assertNotIn("native_thread_owned", current)
        self.assertNotIn("native_cwd", current)
        self.assertEqual(len(current["turns"]), 1, "the turn's own work was lost")

    # --- #6: /session/import -------------------------------------------

    def test_a_stale_turn_checkpoint_cannot_revert_an_import_pin(self):
        self._session("s1")
        stale = server.load_session("s1")  # loaded BEFORE the import
        handler = FakeHandler()
        commands._session_import(handler, None, {"session_id": "s1", "imported": True})
        self.assertEqual(handler.status, 200)
        server.save_session(stale)  # the turn's own unprotected checkpoint
        current = server.load_session("s1")
        self.assertTrue(current.get("user_imported"))

    def test_a_stale_turn_checkpoint_cannot_revert_an_unpin(self):
        self._session("s1", user_imported=True)
        stale = server.load_session("s1")  # loaded BEFORE the un-import
        handler = FakeHandler()
        commands._session_import(handler, None, {"session_id": "s1", "imported": False})
        self.assertEqual(handler.status, 200)
        server.save_session(stale)
        current = server.load_session("s1")
        self.assertFalse(current.get("user_imported"))

    # --- round 7: two-session backend reload isolation ------------------

    def test_updating_one_session_never_lands_on_the_other(self):
        """The two-control widget test proves this on screen; this proves
        it on disk -- the actual persistence and reload path each
        SessionModelControls callback ultimately drives."""
        self._session("architect-session", backend={"model": "gpt-5.5", "effort": "low"})
        self._session("builder-session", backend={"model": "gpt-5.5", "effort": "low"})

        server.ui_update_session("architect-session", model="gpt-5.6-sol")
        server.ui_update_session("builder-session", effort="high")

        architect = server.load_session("architect-session")
        builder = server.load_session("builder-session")

        self.assertEqual(architect["backend"]["model"], "gpt-5.6-sol")
        self.assertEqual(architect["backend"].get("effort", "low"), "low")
        self.assertEqual(builder["backend"]["model"], "gpt-5.5")
        self.assertEqual(builder["backend"]["effort"], "high")


if __name__ == "__main__":
    unittest.main()
