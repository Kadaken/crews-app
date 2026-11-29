"""The standard the workbench ships with.

The app had the PQPW commands in its palette and no idea what PQPW meant: the
meaning lived in one person's home folder, so a fresh install sent an agent a
phrase it had never seen. These tests exist so that cannot come back — the
buttons and the meaning must ship together or neither is worth anything.
"""
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402


class ShippedStandardTests(unittest.TestCase):
    def test_the_standard_travels_with_the_app(self):
        # Not read from a file on one machine: a constant in the source, so a
        # fresh install means the same thing by PQPW as this one does.
        self.assertIsInstance(server.PQPW_STANDARD_PROMPT, str)
        self.assertIn("PQPW", server.PQPW_STANDARD_PROMPT)
        self.assertIn("Premium Quality Premium Work", server.PQPW_STANDARD_PROMPT)

    def test_it_names_all_four_honesty_levels(self):
        # The levels are the part that stops "done" meaning nothing.
        for level in ("BUILT", "TESTED", "VERIFIED", "PROVEN"):
            self.assertIn(level, server.PQPW_STANDARD_PROMPT, level)

    def test_it_carries_the_rules_that_change_behaviour(self):
        text = server.PQPW_STANDARD_PROMPT.lower()
        for rule in (
            "fix the cause",
            "silence",
            "one way to do a job",
            "measured",
            "one thing at a time",
        ):
            self.assertIn(rule, text, rule)

    def test_it_stays_short_enough_to_ride_on_every_turn(self):
        # It is sent with every single turn, so its length is a running cost
        # for as long as the app exists. A number, not a feeling.
        words = len(server.PQPW_STANDARD_PROMPT.split())
        # The cap rose once, from 320, to make room for the rule against
        # fanning work out to helper agents -- the one rule that changes what a
        # turn COSTS rather than how it reads. 44 words against a turn that
        # spent fifteen helpers on moving a badge.
        self.assertLess(words, 350, f"the shipped standard has grown to {words} words")

    def test_it_tells_agents_not_to_fan_work_out(self):
        # Measured on one real turn: a request to move a badge and change a
        # panel became 125 tool calls and 15 helpers over thirty minutes, with
        # orchestration set to direct -- nothing had asked it to delegate, and
        # nothing had told it not to.
        text = server.PQPW_STANDARD_PROMPT
        self.assertIn("Do the work yourself", text)
        self.assertIn("use ONE", text)

    def test_it_is_on_unless_deliberately_turned_off(self):
        with mock.patch.object(server, "load_json", return_value={}):
            self.assertTrue(server.pqpw_standard_enabled())
        with mock.patch.object(server, "load_json", return_value={"pqpw_standard": False}):
            self.assertFalse(server.pqpw_standard_enabled())
        with mock.patch.object(server, "load_json", return_value={"pqpw_standard": True}):
            self.assertTrue(server.pqpw_standard_enabled())

    def test_a_missing_config_file_still_leaves_it_on(self):
        # A broken or absent config must not quietly drop the standard.
        with mock.patch.object(server, "load_json", return_value=None):
            self.assertTrue(server.pqpw_standard_enabled())


if __name__ == "__main__":
    unittest.main()


class RiskRuleTests(unittest.TestCase):
    """A risk is one line, then the work proceeds.

    Reported after an agent opened with a recommendation NOT to do the work,
    and offered a smaller version instead, because a social plan that evening
    might be disturbed: "it treats my sessiosn with robin like doing the work
    i want it to do will interfere with us testing it".
    """

    def test_the_standard_says_a_risk_does_not_stop_the_work(self):
        text = server.PQPW_STANDARD_PROMPT.lower()
        self.assertIn("a risk is one line", text)
        self.assertIn("do the work anyway", text)

    def test_it_forbids_the_three_things_that_actually_happened(self):
        text = server.PQPW_STANDARD_PROMPT.lower()
        self.assertIn("recommendation against", text)
        self.assertIn("smaller version", text)
        self.assertIn("withhold", text)

    def test_it_still_stops_for_something_irreversible(self):
        # Carrying on regardless is not the rule; deciding FOR him is.
        self.assertIn("destructive or irreversible", server.PQPW_STANDARD_PROMPT)
