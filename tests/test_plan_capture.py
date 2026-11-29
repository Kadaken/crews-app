"""The agent's plan, kept instead of thrown away.

Crews could show every step an agent had TAKEN and never what it intended to do.
The plan was there all along — Claude keeps a running todo list and rewrites it
as the work moves — and the bridge discarded the contents, reporting the bare
words "Updated its plan". These tests keep it captured.
"""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402


class PlanCaptureTests(unittest.TestCase):
    def test_a_real_todo_list_becomes_a_plan(self):
        steps = server.plan_from_todo_input(
            {
                "todos": [
                    {"content": "Read the failing test", "status": "completed"},
                    {"content": "Find the cause", "status": "in_progress"},
                    {"content": "Write the fix", "status": "pending"},
                ]
            }
        )
        self.assertEqual(
            steps,
            [
                {"text": "Read the failing test", "state": "done"},
                {"text": "Find the cause", "state": "doing"},
                {"text": "Write the fix", "state": "todo"},
            ],
        )

    def test_the_three_states_are_plain_words(self):
        # "pending/in_progress/completed" is the agent's vocabulary, not his.
        for status, expected in (
            ("pending", "todo"),
            ("in_progress", "doing"),
            ("completed", "done"),
        ):
            steps = server.plan_from_todo_input(
                {"todos": [{"content": "x", "status": status}]}
            )
            self.assertEqual(steps[0]["state"], expected, status)

    def test_an_unknown_state_is_treated_as_not_started(self):
        steps = server.plan_from_todo_input(
            {"todos": [{"content": "x", "status": "banana"}]}
        )
        self.assertEqual(steps[0]["state"], "todo")

    def test_a_step_with_no_words_is_skipped_not_invented(self):
        steps = server.plan_from_todo_input(
            {
                "todos": [
                    {"content": "", "status": "pending"},
                    {"status": "pending"},
                    "not a step at all",
                    {"content": "The real one", "status": "pending"},
                ]
            }
        )
        self.assertEqual([s["text"] for s in steps], ["The real one"])

    def test_the_active_wording_is_used_when_there_is_no_other(self):
        steps = server.plan_from_todo_input(
            {"todos": [{"activeForm": "Finding the cause", "status": "in_progress"}]}
        )
        self.assertEqual(steps[0]["text"], "Finding the cause")

    def test_rubbish_produces_no_plan_rather_than_a_wrong_one(self):
        for junk in ({}, {"todos": None}, {"todos": "nope"}, None):
            self.assertEqual(server.plan_from_todo_input(junk), [])


if __name__ == "__main__":
    unittest.main()
