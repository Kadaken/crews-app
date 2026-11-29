"""BUILD 53 correction (Architect return, 2026-09-17): the real, single
atomic turn-admission boundary (admit_relay_handoff_turn(),
find_admitted_relay_turn()), for a Relay handoff carrying a stable
idempotency key. The actual persisted turn IS the admission record --
there is no separate key-only receipt map. Every test here counts real
persisted turns in the session's own `turns` list, never a fake map or a
fake admittedTurns set.
"""
import os
import shutil
import sys
import tempfile
import threading
import unittest
import uuid

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as server  # noqa: E402


class RelayHandoffAdmissionTests(unittest.TestCase):
    def setUp(self):
        self._dir = tempfile.mkdtemp()
        self._old_sess_dir = server.SESS_DIR
        self._old_debug = server.DEBUG_LOG_FILE
        server.SESS_DIR = self._dir
        server.DEBUG_LOG_FILE = os.path.join(self._dir, "debug.jsonl")
        server.ACTIVE_TURNS.clear()

    def tearDown(self):
        server.ACTIVE_TURNS.clear()
        server.SESS_DIR = self._old_sess_dir
        server.DEBUG_LOG_FILE = self._old_debug
        shutil.rmtree(self._dir, ignore_errors=True)

    def _session(self, session_id="target-1"):
        server.save_session({"id": session_id, "title": "target", "turns": []})
        return session_id

    def _persist(self, session_id, key, prompt="hello", turn_id=None):
        """Mirrors /send's real _persist_turn() closure: reload, append a
        turn (carrying the key, exactly as the real handler now sets
        turn["handoff_admission_key"] before calling
        admit_relay_handoff_turn()), save, return the turn id."""

        def _run():
            session = server.load_session(session_id)
            turn = {
                "id": turn_id or str(uuid.uuid4()),
                "status": "running",
                "prompt": prompt,
            }
            if key:
                turn["handoff_admission_key"] = key
            session.setdefault("turns", []).append(turn)
            server.save_session(session)
            return turn["id"]

        return _run

    def _turns(self, session_id):
        return server.load_session(session_id).get("turns") or []

    # 1. failure after preliminary preparation but before durable turn
    # append leaves no admission; retry appends exactly one keyed turn.
    def test_pre_append_failure_leaves_no_turn_retry_creates_exactly_one(self):
        session_id = self._session()

        def _raises_before_append():
            raise RuntimeError("simulated failure before any append")

        with self.assertRaises(RuntimeError):
            server.admit_relay_handoff_turn(
                session_id, object(), "key-pre-append", _raises_before_append
            )
        self.assertEqual(self._turns(session_id), [])
        self.assertNotIn(session_id, server.ACTIVE_TURNS)

        outcome, payload = server.admit_relay_handoff_turn(
            session_id, object(), "key-pre-append", self._persist(session_id, "key-pre-append")
        )
        self.assertEqual(outcome, "admitted")
        turns = self._turns(session_id)
        self.assertEqual(len(turns), 1)
        self.assertEqual(turns[0]["id"], payload)

    # 2. failure of the atomic turn save leaves neither keyed turn nor
    # admission; retry appends exactly one.
    def test_save_failure_leaves_no_turn_retry_creates_exactly_one(self):
        session_id = self._session()
        real_save_session = server.save_session

        def _persist_then_fail_save():
            session = server.load_session(session_id)
            turn = {"id": str(uuid.uuid4()), "status": "running", "handoff_admission_key": "key-save-fail"}
            session.setdefault("turns", []).append(turn)
            raise RuntimeError("simulated save failure")

        with self.assertRaises(RuntimeError):
            server.admit_relay_handoff_turn(
                session_id, object(), "key-save-fail", _persist_then_fail_save
            )
        self.assertEqual(self._turns(session_id), [])
        self.assertNotIn(session_id, server.ACTIVE_TURNS)
        self.assertIs(server.save_session, real_save_session)

        outcome, payload = server.admit_relay_handoff_turn(
            session_id, object(), "key-save-fail", self._persist(session_id, "key-save-fail")
        )
        self.assertEqual(outcome, "admitted")
        self.assertEqual(len(self._turns(session_id)), 1)

    # 3. response lost after durable keyed turn save, then retry returns
    # the same actual turn id and the durable session still has exactly
    # one matching turn.
    def test_response_lost_after_save_retry_returns_same_turn_no_duplicate(self):
        session_id = self._session()

        first_outcome, first_id = server.admit_relay_handoff_turn(
            session_id, object(), "key-lost-response", self._persist(session_id, "key-lost-response")
        )
        self.assertEqual(first_outcome, "admitted")

        retry_outcome, retry_turn = server.admit_relay_handoff_turn(
            session_id, object(), "key-lost-response", self._persist(session_id, "key-lost-response")
        )
        self.assertEqual(retry_outcome, "duplicate")
        self.assertEqual(retry_turn["id"], first_id)

        matching = [
            t for t in self._turns(session_id)
            if t.get("handoff_admission_key") == "key-lost-response"
        ]
        self.assertEqual(len(matching), 1)

    # 4. two concurrent admissions for one key leave exactly one actual
    # matching turn in the session and return its one id.
    def test_two_concurrent_admissions_leave_exactly_one_matching_turn(self):
        session_id = self._session()
        results = [None, None]

        def _run(index):
            results[index] = server.admit_relay_handoff_turn(
                session_id,
                object(),
                "key-concurrent",
                self._persist(session_id, "key-concurrent"),
            )

        threads = [
            threading.Thread(target=_run, args=(0,)),
            threading.Thread(target=_run, args=(1,)),
        ]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()

        outcomes = sorted(outcome for outcome, _ in results)
        self.assertEqual(outcomes, ["admitted", "duplicate"])
        admitted_id = next(payload for outcome, payload in results if outcome == "admitted")
        duplicate_turn = next(payload for outcome, payload in results if outcome == "duplicate")
        self.assertEqual(duplicate_turn["id"], admitted_id)

        matching = [
            t for t in self._turns(session_id)
            if t.get("handoff_admission_key") == "key-concurrent"
        ]
        self.assertEqual(len(matching), 1)

    # 5. an already-active keyed turn deduplicates before the generic
    # busy rejection.
    def test_active_keyed_turn_deduplicates_before_busy_rejection(self):
        session_id = self._session()

        outcome, admitted_id = server.admit_relay_handoff_turn(
            session_id, object(), "key-active", self._persist(session_id, "key-active")
        )
        self.assertEqual(outcome, "admitted")
        self.assertIn(session_id, server.ACTIVE_TURNS)  # still "running"

        dup_outcome, dup_turn = server.admit_relay_handoff_turn(
            session_id, object(), "key-active", self._persist(session_id, "key-active")
        )
        self.assertEqual(dup_outcome, "duplicate")
        self.assertEqual(dup_turn["id"], admitted_id)

        # A genuinely different key, while the first is still active, DOES
        # hit the ordinary busy rejection.
        busy_outcome, busy_payload = server.admit_relay_handoff_turn(
            session_id, object(), "key-different", self._persist(session_id, "key-different")
        )
        self.assertEqual(busy_outcome, "busy")
        self.assertIsNone(busy_payload)

    # 6. after more than 64 later turns, retrying the original key still
    # resolves to the original actual turn and cannot create another.
    def test_original_key_resolves_after_many_later_turns_no_cap(self):
        session_id = self._session()

        outcome, original_id = server.admit_relay_handoff_turn(
            session_id, object(), "key-original", self._persist(session_id, "key-original")
        )
        self.assertEqual(outcome, "admitted")
        server.ACTIVE_TURNS.pop(session_id, None)  # the original turn "finished"

        session = server.load_session(session_id)
        for i in range(70):
            session.setdefault("turns", []).append(
                {"id": f"later-turn-{i}", "status": "completed", "prompt": f"later {i}"}
            )
        server.save_session(session)
        self.assertGreater(len(self._turns(session_id)), 64)

        retry_outcome, retry_turn = server.admit_relay_handoff_turn(
            session_id, object(), "key-original", self._persist(session_id, "key-original")
        )
        self.assertEqual(retry_outcome, "duplicate")
        self.assertEqual(retry_turn["id"], original_id)
        matching = [
            t for t in self._turns(session_id)
            if t.get("handoff_admission_key") == "key-original"
        ]
        self.assertEqual(len(matching), 1)

    # 7. a stale checkpoint cannot erase the keyed actual turn, using the
    # existing turn preservation/merge contract rather than a parallel map.
    def test_a_stale_checkpoint_cannot_erase_the_keyed_turn(self):
        session_id = self._session()
        # A long-running, unrelated turn loaded its own copy of the session
        # BEFORE the keyed turn below was ever admitted.
        stale_copy = server.load_session(session_id)

        outcome, admitted_id = server.admit_relay_handoff_turn(
            session_id, object(), "key-stale-checkpoint", self._persist(session_id, "key-stale-checkpoint")
        )
        self.assertEqual(outcome, "admitted")

        # That stale copy (missing the keyed turn entirely) now gets saved,
        # as an ordinary periodic checkpoint would.
        server.save_session(stale_copy)

        on_disk = server.load_session(session_id)
        matching = [
            t for t in on_disk.get("turns") or []
            if t.get("handoff_admission_key") == "key-stale-checkpoint"
        ]
        self.assertEqual(
            len(matching), 1,
            "a stale checkpoint save must never erase the keyed turn",
        )
        self.assertEqual(matching[0]["id"], admitted_id)

    # START 87: preserve_concurrent_session_fields()'s new turns merge is
    # scoped to ONLY keyed turns -- a blanket "every missing disk turn is
    # additive" rule would resurrect stale turns whenever
    # refresh_session_from_native_transcript() intentionally REPLACES
    # session["turns"] wholesale. An ordinary intentional replacement must
    # stay replaced; a concurrently-added keyed Relay admission turn must
    # still never be erased.
    def test_an_intentional_turn_list_replacement_stays_replaced_while_a_keyed_turn_survives(
        self,
    ):
        session_id = self._session()
        old_turn = {"id": "old-native-turn", "status": "completed", "prompt": "old"}
        server.save_session(
            {"id": session_id, "title": "target", "turns": [old_turn]}
        )

        # A concurrent Relay admission adds a keyed turn while some other
        # process still holds a stale in-memory copy from before the
        # replacement below.
        stale_copy_before_replacement = server.load_session(session_id)
        outcome, admitted_id = server.admit_relay_handoff_turn(
            session_id, object(), "key-during-replacement",
            self._persist(session_id, "key-during-replacement"),
        )
        self.assertEqual(outcome, "admitted")

        # An ordinary, intentional full replacement -- exactly what
        # refresh_session_from_native_transcript() does: session["turns"]
        # is deliberately replaced wholesale with a fresh transcript that
        # no longer includes old_turn at all.
        replaced = server.load_session(session_id)
        new_native_turn = {"id": "new-native-turn", "status": "completed", "prompt": "new"}
        replaced["turns"] = [new_native_turn]
        server.save_session(replaced)

        on_disk_ids = {t["id"] for t in self._turns(session_id)}
        self.assertNotIn(
            "old-native-turn", on_disk_ids,
            "an intentional full replacement must stay replaced, not be "
            "made additive",
        )
        self.assertIn("new-native-turn", on_disk_ids)
        self.assertIn(
            admitted_id, on_disk_ids,
            "the concurrently-added keyed turn must survive the replacement",
        )

        # And the earlier, genuinely stale (pre-admission) checkpoint still
        # cannot erase the keyed turn either.
        server.save_session(stale_copy_before_replacement)
        final_ids = {t["id"] for t in self._turns(session_id)}
        self.assertIn(admitted_id, final_ids)

    # 8. ordinary unkeyed turn admission remains unchanged.
    def test_ordinary_unkeyed_admission_never_deduplicates(self):
        session_id = self._session()

        outcome1, id1 = server.admit_relay_handoff_turn(
            session_id, object(), "", self._persist(session_id, "")
        )
        self.assertEqual(outcome1, "admitted")
        server.ACTIVE_TURNS.pop(session_id, None)

        # A second unkeyed call is a completely ordinary new turn -- it
        # never searches for or dedupes against the first.
        outcome2, id2 = server.admit_relay_handoff_turn(
            session_id, object(), "", self._persist(session_id, "")
        )
        self.assertEqual(outcome2, "admitted")
        self.assertNotEqual(id1, id2)
        self.assertEqual(len(self._turns(session_id)), 2)
        for turn in self._turns(session_id):
            self.assertNotIn("handoff_admission_key", turn)


if __name__ == "__main__":
    unittest.main()
