"""A ceiling on helper agents, because a prompt is not a defence.

Measured on one real turn: a request to move a badge and change a panel became
125 tool calls and 15 helper agents over thirty minutes, with orchestration set
to "direct" -- nothing had asked it to delegate. Reported: "this must have
killed my usage for a few simple tasks."

Each helper rebuilds the entire context before it starts, so the count of
helpers is the number that turns a small job expensive.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


class HelperCap(unittest.TestCase):
    def test_off_unless_set(self):
        # A cap that fires on legitimate work teaches you to raise it until it
        # means nothing. Same rule as the spend and time ceilings.
        self.assertEqual(srv.turn_limit_breach(0, 0, {}, helpers=99), "")
        self.assertEqual(
            srv.turn_limit_breach(0, 0, {"turn_helper_limit": 0}, helpers=99), ""
        )

    def test_under_the_cap_is_allowed(self):
        limits = {"turn_helper_limit": 4}
        self.assertEqual(srv.turn_limit_breach(0, 0, limits, helpers=3), "")

    def test_at_the_cap_stops_the_turn(self):
        limits = {"turn_helper_limit": 4}
        reason = srv.turn_limit_breach(0, 0, limits, helpers=4)
        self.assertIn("4 helper agents", reason)
        self.assertIn("rebuilds the whole context", reason)

    def test_the_reason_says_what_to_do_about_it(self):
        # Rule 15: a message nobody can act on is the same as no message.
        reason = srv.turn_limit_breach(0, 0, {"turn_helper_limit": 2}, helpers=9)
        self.assertIn("limit of 2", reason)

    def test_nonsense_values_do_not_stop_a_turn(self):
        self.assertEqual(
            srv.turn_limit_breach(0, 0, {"turn_helper_limit": "four"}, helpers=9), ""
        )
        self.assertEqual(
            srv.turn_limit_breach(0, 0, {"turn_helper_limit": 3}, helpers=None), ""
        )

    def test_the_count_never_goes_down(self):
        # The cost of a helper is paid when it STARTS, so fifteen run one after
        # another must count fifteen -- not one at a time.
        source = open(
            os.path.join(
                os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                "crews_server.py",
            ),
            encoding="utf-8",
        ).read()
        self.assertIn("control.helpers_started += 1", source)
        self.assertNotIn("control.helpers_started -= 1", source)

    def test_a_turn_starts_with_none(self):
        self.assertEqual(srv.TurnControl().helpers_started, 0)


if __name__ == "__main__":
    unittest.main()
