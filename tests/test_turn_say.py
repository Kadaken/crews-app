"""Answering a question without going through the queue.

Proven end to end against a live turn on 2026-08-26: a turn wrote a question,
started `sleep 45`, /turn/say delivered "yes, banana-7719" mid-sleep, and the
model wrote back "HEARD: yes, banana-7719". This route had no tests at all
before that, so the refusals it depends on are pinned here.

The refusals matter as much as the delivery: the app falls back to the queue
only because a refusal is honest. A silent drop would lose the answer.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


class SayIntoLiveTurn(unittest.TestCase):
    def test_no_session_id_is_refused(self):
        ok, message = srv.say_into_live_turn("", "yes")
        self.assertFalse(ok)
        self.assertIn("session", message)

    def test_empty_text_is_refused(self):
        ok, message = srv.say_into_live_turn("some-session", "   ")
        self.assertFalse(ok)
        self.assertIn("nothing", message)

    def test_a_session_with_no_running_turn_is_refused_not_swallowed(self):
        # The caller queues the answer instead. A silent success here would
        # lose it, which is the failure the whole route exists to avoid.
        ok, message = srv.say_into_live_turn(
            "definitely-not-a-running-session", "yes"
        )
        self.assertFalse(ok)
        self.assertTrue(message.strip(), "refused without saying why")

    def test_the_route_is_registered(self):
        source = open(
            os.path.join(
                os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                "crews_server.py",
            ),
            encoding="utf-8",
        ).read()
        self.assertIn('"/turn/say"', source)


if __name__ == "__main__":
    unittest.main()
