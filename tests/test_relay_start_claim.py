"""BUILD 52 correction: the durable, atomic one-time starting-instruction
claim (POST /session/relay-start-claim). Narrow and single-purpose -- not
a generic session-field patch, and not an overload of
relay_last_forwarded_key (a different concept: the most recent already-
forwarded reply, not the first-ever starting kickoff).
"""
import os
import shutil
import sys
import tempfile
import threading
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


class RelayStartClaimTests(unittest.TestCase):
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

    def _pair(self, architect_id="architect-1", builder_id="builder-1"):
        server.save_session({"id": architect_id, "title": "architect", "turns": []})
        server.save_session({"id": builder_id, "title": "builder", "turns": []})
        commands._session_relay(
            FakeHandler(),
            None,
            {
                "architect_session_id": architect_id,
                "builder_session_id": builder_id,
            },
        )
        return architect_id, builder_id

    def _claim(self, session_id):
        handler = FakeHandler()
        commands._session_relay_start_claim(
            handler, None, {"session_id": session_id}
        )
        return handler

    def test_the_first_claim_wins_and_sets_a_durable_timestamp(self):
        architect_id, _ = self._pair()

        handler = self._claim(architect_id)

        self.assertEqual(handler.status, 200)
        self.assertTrue(handler.payload["ok"])
        self.assertTrue(handler.payload["claimed"])
        self.assertTrue(handler.payload["sent_at"])
        on_disk = server.load_session(architect_id)
        self.assertEqual(
            on_disk["relay_starting_instruction_sent_at"], handler.payload["sent_at"]
        )

    def test_a_second_claim_after_the_first_returns_false_and_does_not_move_the_timestamp(
        self,
    ):
        architect_id, _ = self._pair()
        first = self._claim(architect_id)
        second = self._claim(architect_id)

        self.assertFalse(second.payload["claimed"])
        self.assertEqual(second.payload["sent_at"], first.payload["sent_at"])

    def test_a_later_claim_after_a_reload_restart_remains_false(self):
        architect_id, _ = self._pair()
        first = self._claim(architect_id)

        # Simulate a full process restart: nothing survives except disk.
        server.SESS_DIR = self._dir  # unchanged path, but reload from scratch
        reloaded = server.load_session(architect_id)
        self.assertEqual(
            reloaded["relay_starting_instruction_sent_at"], first.payload["sent_at"]
        )

        after_restart = self._claim(architect_id)
        self.assertFalse(after_restart.payload["claimed"])
        self.assertEqual(after_restart.payload["sent_at"], first.payload["sent_at"])

    def test_two_simultaneous_claims_produce_exactly_one_true_and_one_false(self):
        architect_id, _ = self._pair()
        results = [None, None]

        def _run(index):
            results[index] = self._claim(architect_id).payload["claimed"]

        threads = [
            threading.Thread(target=_run, args=(0,)),
            threading.Thread(target=_run, args=(1,)),
        ]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()

        self.assertEqual(sorted(results), [False, True])

    def test_a_non_architect_session_is_rejected_plainly(self):
        _, builder_id = self._pair()

        handler = self._claim(builder_id)

        self.assertFalse(handler.payload["ok"])
        self.assertIn("Architect", handler.payload["error"])
        on_disk = server.load_session(builder_id)
        self.assertNotIn("relay_starting_instruction_sent_at", on_disk)

    def test_a_missing_session_is_rejected_plainly(self):
        handler = self._claim("no-such-session")

        self.assertFalse(handler.payload["ok"])

    def test_an_unpaired_session_is_rejected_plainly(self):
        server.save_session({"id": "solo-1", "title": "solo", "turns": []})

        handler = self._claim("solo-1")

        self.assertFalse(handler.payload["ok"])

    def test_a_stale_in_flight_turn_save_cannot_erase_the_claim(self):
        architect_id, _ = self._pair()
        claimed = self._claim(architect_id)

        # A long-running turn loaded its own copy of the session BEFORE the
        # claim was set, and only now gets around to its periodic
        # checkpoint save -- the exact shape relay_last_forwarded_key's own
        # protection already guards against.
        stale_copy = server.load_session(architect_id)
        stale_copy.pop("relay_starting_instruction_sent_at", None)
        server.save_session(stale_copy)

        on_disk = server.load_session(architect_id)
        self.assertEqual(
            on_disk["relay_starting_instruction_sent_at"],
            claimed.payload["sent_at"],
            "a stale checkpoint save must never erase the durable claim",
        )


if __name__ == "__main__":
    unittest.main()
