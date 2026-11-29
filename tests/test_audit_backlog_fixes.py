"""The eight-item backend audit backlog (2026-07-25), fixed 2026-09-08.

Each of these was found by an overnight server review and left in
FINDINGS_OUTSIDE_SCOPE.md untouched. They are silent faults — not one of them
announces itself — so a test is the only thing that keeps them fixed.
"""
import ast
import json
import os
import sys
import threading
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402

SOURCE = open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8").read()
TREE = ast.parse(SOURCE)


def function_named(name):
    for node in ast.walk(TREE):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            if node.name == name:
                return node
    raise AssertionError(f"no function named {name}")


class TwoThreadsCannotTearTheReplyStream(unittest.TestCase):
    """The stall watchdog emits from its own thread while the turn emits from
    the main one. Interleaved writes produce half of one JSON line glued to
    half of another, which the app drops — losing a real event in silence."""

    def test_every_emit_write_is_under_a_lock(self):
        start = SOURCE.index("        def emit(event):")
        block = SOURCE[start : start + 700]
        self.assertIn("emit_lock = threading.Lock()", SOURCE)
        self.assertIn("with emit_lock:", block)
        # The bytes are built OUTSIDE the lock and written inside it; holding
        # the lock across json.dumps would serialise the whole turn.
        self.assertLess(block.index("line = ("), block.index("with emit_lock:"))


class ConfigWritesCannotClobberEachOther(unittest.TestCase):
    def test_every_config_save_holds_the_lock(self):
        lines = SOURCE.split("\n")
        unlocked = []
        for index, line in enumerate(lines):
            if "save_json(CONFIG_FILE" not in line:
                continue
            window = "\n".join(lines[max(0, index - 80) : index])
            if "with locked_config():" not in window:
                unlocked.append(index + 1)
        self.assertEqual(unlocked, [], f"unlocked config writes at {unlocked}")

    def test_the_lock_is_re_entrant_so_nested_writers_do_not_deadlock(self):
        with srv.locked_config():
            with srv.locked_config():
                pass


class OneProjectStateFileOneWriter(unittest.TestCase):
    def test_the_state_file_has_a_lock(self):
        self.assertIn("def locked_project_state(state_path)", SOURCE)

    def test_it_re_reads_inside_the_lock(self):
        # Applying a delta to a copy read BEFORE the local model ran would
        # erase whatever another chat appended in the meantime.
        start = SOURCE.index("    wrote = False\n    if status or entries:")
        block = SOURCE[start : start + 900]
        self.assertIn("with locked_project_state(state_path):", block)
        self.assertLess(
            block.index("with locked_project_state"),
            block.index("apply_state_delta("),
        )

    def test_an_unwritable_folder_does_not_cost_the_caller_its_update(self):
        with srv.locked_project_state("/proc/definitely-not-writable/STATE.md"):
            pass

    def test_it_actually_excludes_a_second_thread(self):
        import tempfile

        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "AGENT_STATE.md")
            order = []

            def second():
                with srv.locked_project_state(path):
                    order.append("second")

            with srv.locked_project_state(path):
                thread = threading.Thread(target=second)
                thread.start()
                thread.join(0.3)
                order.append("first")
            thread.join(2)
            self.assertEqual(order, ["first", "second"])


class NothingIsLeftBehindOnFailure(unittest.TestCase):
    def test_a_failed_save_removes_its_temp_file(self):
        import tempfile

        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "thing.json")
            with self.assertRaises(TypeError):
                srv.save_json(path, {"bad": {1, 2, 3}})  # a set is not JSON
            leftovers = [name for name in os.listdir(folder) if ".tmp-" in name]
            self.assertEqual(leftovers, [], f"left behind: {leftovers}")

    def test_a_good_save_still_lands(self):
        import tempfile

        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "thing.json")
            srv.save_json(path, {"ok": True})
            self.assertEqual(json.load(open(path)), {"ok": True})
            self.assertEqual(
                [name for name in os.listdir(folder) if ".tmp-" in name], []
            )


class ATornFileDoesNotTakeDownTheReader(unittest.TestCase):
    def test_half_a_character_at_the_end_is_skipped_not_raised(self):
        import tempfile

        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "rollout.jsonl")
            with open(path, "wb") as handle:
                handle.write(b'{"a": 1}\n')
                handle.write(b'{"b": 2}\n')
                # A codex rollout being written right now, cut mid-character.
                handle.write(b'{"c": "\xe2\x9c')
            rows = list(srv.read_jsonl_lines(path))
            self.assertEqual(rows, [{"a": 1}, {"b": 2}])


class LongCommandsAndSlowModelsStayOffTheResponsePath(unittest.TestCase):
    def test_the_file_list_cannot_hang_a_request(self):
        node = function_named("aider_editable_files")
        block = ast.get_source_segment(SOURCE, node)
        self.assertIn("timeout=20", block)
        self.assertIn("subprocess.TimeoutExpired", block)
        # And says so rather than looking like an empty repository.
        self.assertIn("aider_file_list_timed_out", block)

    def test_handoff_staging_does_not_hold_up_the_turn(self):
        self.assertIn("def _background_stage_handoff(session)", SOURCE)
        self.assertIn("target=_background_stage_handoff", SOURCE)
        # The inline call at turn completion is gone.
        self.assertNotIn("                stage_handoff(session)\n", SOURCE)
        # A failure is still reported.
        block = ast.get_source_segment(
            SOURCE, function_named("_background_stage_handoff")
        )
        self.assertIn("handoff_stage_failed", block)


class ATerminalThatFailsDoesNotLeaveItsProgramRunning(unittest.TestCase):
    def test_closing_ends_a_still_running_child(self):
        start = SOURCE.index("    def close(self):\n        self._closed = True")
        block = SOURCE[start : start + 1400]
        self.assertIn("if self.process.poll() is None:", block)
        self.assertIn("stop_process_tree(self.process, hard=False)", block)
        self.assertIn("stop_process_tree(self.process, hard=True)", block)


if __name__ == "__main__":
    unittest.main()
