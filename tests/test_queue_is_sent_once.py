"""A queued message is sent once. Never again, never on its own.

Seen 2026-09-08: one queued prompt ran four times in the same chat, the last
two three seconds apart -- once by the app, once by hand, because it was
back in the queue after being sent. The turn that was running had loaded the
session at its start and kept checkpointing that stale copy, and every
checkpoint put the old queue back over the empty one the app had just saved.
The app then took the session's copy as the durable one and fired it again.

Rule: only /session/queue writes the queue. Disk is authoritative for it in
every other save, and the endpoint's own write is authoritative over disk.
"""
import json
import os
import shutil
import sys
import tempfile
import unittest
from copy import deepcopy

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as server  # noqa: E402


class QueueIsSentOnce(unittest.TestCase):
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

    def _disk(self, session_id):
        with open(server.session_path(session_id), encoding="utf-8") as handle:
            return json.load(handle)

    def _session(self, queue):
        return {
            "id": "chat-1",
            "title": "chat",
            "turns": [],
            "queued_prompts": deepcopy(queue),
            "updated_at": server.now_iso(),
        }

    def test_a_running_turn_cannot_put_a_sent_message_back(self):
        pending = [{"prompt": "think outside the box", "model": "opus"}]
        # The turn starts while one message is queued, and holds that copy.
        stale = self._session(pending)
        server.save_session(stale)
        # The app sends the message and empties the queue.
        emptied = server.load_session("chat-1")
        emptied["queued_prompts"] = []
        server.save_session(emptied, authoritative_fields=("queued_prompts",))
        self.assertEqual(self._disk("chat-1")["queued_prompts"], [])
        # The turn checkpoints its stale copy.
        stale["turns"].append({"prompt": "work", "status": "completed"})
        server.save_session(stale)
        disk = self._disk("chat-1")
        self.assertEqual(disk["queued_prompts"], [], "the sent message came back")
        self.assertEqual(len(disk["turns"]), 1, "the turn's own work was lost")

    def test_the_queue_endpoint_write_wins_over_disk(self):
        server.save_session(self._session([{"prompt": "old"}]))
        fresh = server.load_session("chat-1")
        fresh["queued_prompts"] = [{"prompt": "old"}, {"prompt": "new"}]
        server.save_session(fresh, authoritative_fields=("queued_prompts",))
        self.assertEqual(
            [q["prompt"] for q in self._disk("chat-1")["queued_prompts"]],
            ["old", "new"],
        )

    def test_a_queue_added_during_a_turn_survives_the_turn_checkpoint(self):
        stale = self._session([])
        server.save_session(stale)
        queued = server.load_session("chat-1")
        queued["queued_prompts"] = [{"prompt": "after this, do X"}]
        server.save_session(queued, authoritative_fields=("queued_prompts",))
        server.save_session(stale)
        self.assertEqual(
            [q["prompt"] for q in self._disk("chat-1")["queued_prompts"]],
            ["after this, do X"],
        )


if __name__ == "__main__":
    unittest.main()
