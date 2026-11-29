"""BUILD 33 (Section M) — serialize the local edit_file race.

Two concurrent `edit_file` tool calls against the same path, both forced
to read the same original text before either replaces it, used to both
report success and both emit a fileChange event -- only whichever
os.replace() happened to run last actually survived, silently discarding
the other agent's edit while it believed it had succeeded.

edit_file's read, exact-match validation, and replace now all happen
under the same per-path lock manual viewer saves already use
(_manual_edit_thread_lock), so the second call can only ever run after
the first's whole edit has committed: it re-reads the ALREADY-edited
file, finds old_text no longer matches exactly once, and returns the
existing, honest "matched N times" error instead of a false "OK".

The synchronization below is deterministic, not timing-based: a
threading.Barrier forces both calls' reads to rendezvous before either
proceeds when nothing serializes them (proving the old race), and a
bounded wait timeout means the barrier simply never blocks the fixed
code's second call for real (it is queued behind the lock, never reaches
the read at the same moment as the first call), so the oracle cannot hang
either way.
"""
import os
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402

# Bounded: long enough for two genuinely-concurrent reads to rendezvous,
# short enough that a correctly-serialized second call (which will never
# arrive within this window, since it is blocked on the lock, not merely
# slow) doesn't stall the suite.
BARRIER_TIMEOUT_SECONDS = 0.5
JOIN_TIMEOUT_SECONDS = 10


class LocalToolEditFileConflictTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)

    def _run_concurrent_edits(self, target, edits):
        """`edits` is a list of (old_text, new_text) pairs, one per
        concurrent call. Forces every call's Path.read_text() on `target`
        to rendezvous at a shared Barrier before returning, so calls that
        are NOT serialized by a lock are guaranteed to read the same
        original; a call that IS blocked waiting on a lock never reaches
        the read at the same moment and simply times out of the barrier
        (caught, never raised, never a hang) once its turn actually comes.
        Returns (results, events, threads) -- results/events indexed the
        same as `edits`; every thread is joined with a bound and asserted
        not to still be alive."""
        barrier = threading.Barrier(len(edits))
        real_read_text = Path.read_text

        def patched_read_text(self_path, *args, **kwargs):
            result = real_read_text(self_path, *args, **kwargs)
            if str(self_path) == str(target):
                try:
                    barrier.wait(timeout=BARRIER_TIMEOUT_SECONDS)
                except threading.BrokenBarrierError:
                    pass
            return result

        results = [None] * len(edits)
        events = [[] for _ in edits]

        def call(index, old_text, new_text):
            results[index] = srv.local_tool_result(
                "edit_file",
                {"path": str(target), "old_text": old_text, "new_text": new_text},
                str(self.root),
                events[index].append,
                srv.TurnControl(),
            )

        threads = [
            threading.Thread(target=call, args=(index, old_text, new_text))
            for index, (old_text, new_text) in enumerate(edits)
        ]
        with mock.patch.object(Path, "read_text", patched_read_text):
            for thread in threads:
                thread.start()
            for thread in threads:
                thread.join(timeout=JOIN_TIMEOUT_SECONDS)

        for index, thread in enumerate(threads):
            self.assertFalse(thread.is_alive(), f"edit_file call {index} hung")
        return results, events

    def test_concurrent_edits_produce_exactly_one_success_and_one_visible_conflict(
        self,
    ):
        target = self.root / "shared.txt"
        target.write_text("before UNIQUE_ANCHOR_TOKEN after", encoding="utf-8")

        results, events = self._run_concurrent_edits(
            target,
            [
                ("UNIQUE_ANCHOR_TOKEN", "edit-A-marker"),
                ("UNIQUE_ANCHOR_TOKEN", "edit-B-marker"),
            ],
        )

        successes = [r for r in results if r.startswith("OK:")]
        losers = [r for r in results if not r.startswith("OK:")]
        self.assertEqual(
            len(successes), 1, f"expected exactly one success, got {results}"
        )
        self.assertEqual(len(losers), 1)
        self.assertIn("ERROR:", losers[0])
        self.assertIn("matched 0 times", losers[0])

        total_events = sum(len(bucket) for bucket in events)
        self.assertEqual(
            total_events, 1, "only the winning edit may emit a fileChange event"
        )

        final = target.read_text(encoding="utf-8")
        self.assertIn(
            final, {"before edit-A-marker after", "before edit-B-marker after"}
        )
        # Whichever edit won, its own success message must be the one
        # naming the file, and the surviving content must match it.
        winner_index = results.index(successes[0])
        expected_marker = ["edit-A-marker", "edit-B-marker"][winner_index]
        self.assertIn(expected_marker, final)

        leftovers = [
            name
            for name in os.listdir(self.root)
            if name.startswith("shared.txt") and ".crews-" in name
        ]
        self.assertEqual(leftovers, [])

    def test_concurrent_edits_to_different_files_both_succeed_independently(self):
        # The per-path lock must not serialize unrelated files against each
        # other. Proving that requires the two edits to actually be RUNNING
        # AT THE SAME TIME, not merely both succeeding when called one after
        # another -- a single global lock would pass a sequential call just
        # as easily. Both calls' reads are forced to rendezvous at a shared
        # Barrier(2): under the accepted per-path lock, nothing serializes
        # target_a's edit against target_b's, so both threads reach their
        # own read at essentially the same moment and the barrier is
        # satisfied by both, deterministically. Under a hypothetical global
        # lock, the second thread cannot even begin its read until the
        # first thread's entire protected region (read, validate, replace,
        # emit) has finished and released the lock, so only one thread
        # would ever reach the barrier within its bounded timeout, and it
        # would time out alone -- the explicit rendezvous-count assertion
        # below is what makes that difference visible and fails the test
        # for it, rather than silently swallowing the broken barrier.
        target_a = self.root / "a.txt"
        target_b = self.root / "b.txt"
        target_a.write_text("alpha ANCHOR_A omega", encoding="utf-8")
        target_b.write_text("alpha ANCHOR_B omega", encoding="utf-8")

        barrier = threading.Barrier(2)
        rendezvous_lock = threading.Lock()
        rendezvous_count = [0]
        real_read_text = Path.read_text
        watched = {str(target_a), str(target_b)}

        def patched_read_text(self_path, *args, **kwargs):
            result = real_read_text(self_path, *args, **kwargs)
            if str(self_path) in watched:
                try:
                    barrier.wait(timeout=BARRIER_TIMEOUT_SECONDS)
                except threading.BrokenBarrierError:
                    pass
                else:
                    with rendezvous_lock:
                        rendezvous_count[0] += 1
            return result

        events_a, events_b = [], []
        results = {}

        def call_a():
            results["a"] = srv.local_tool_result(
                "edit_file",
                {"path": str(target_a), "old_text": "ANCHOR_A", "new_text": "done-a"},
                str(self.root),
                events_a.append,
                srv.TurnControl(),
            )

        def call_b():
            results["b"] = srv.local_tool_result(
                "edit_file",
                {"path": str(target_b), "old_text": "ANCHOR_B", "new_text": "done-b"},
                str(self.root),
                events_b.append,
                srv.TurnControl(),
            )

        thread_a = threading.Thread(target=call_a)
        thread_b = threading.Thread(target=call_b)
        with mock.patch.object(Path, "read_text", patched_read_text):
            thread_a.start()
            thread_b.start()
            thread_a.join(timeout=JOIN_TIMEOUT_SECONDS)
            thread_b.join(timeout=JOIN_TIMEOUT_SECONDS)

        self.assertFalse(thread_a.is_alive(), "edit A hung")
        self.assertFalse(thread_b.is_alive(), "edit B hung")

        # The decisive assertion: both reads reached the barrier together.
        # A serializing (e.g. global) lock cannot produce this -- the
        # second thread's read would still be blocked on lock acquisition
        # when the barrier's bounded wait expires, so only one (or zero)
        # rendezvous would ever be recorded.
        self.assertEqual(
            rendezvous_count[0],
            2,
            "both different-file edits must read concurrently, not serially "
            "-- a serializing lock would leave this below 2",
        )

        self.assertTrue(results["a"].startswith("OK:"))
        self.assertTrue(results["b"].startswith("OK:"))
        self.assertEqual(target_a.read_text(encoding="utf-8"), "alpha done-a omega")
        self.assertEqual(target_b.read_text(encoding="utf-8"), "alpha done-b omega")
        self.assertEqual(len(events_a), 1)
        self.assertEqual(len(events_b), 1)


if __name__ == "__main__":
    unittest.main()
