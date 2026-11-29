"""A stopped turn says WHO stopped it.

Measured in one CodeOp chat: 26 of 146 turns ended with the sentence "Turn
stopped." Four unrelated events produced it -- pressing Stop, closing the chat,
a spend or time ceiling, and killing a stale connection to recover from one --
and the sentence was useful for none of them.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


class StopReason(unittest.TestCase):
    def test_pressing_stop_says_so(self):
        control = srv.TurnControl()
        control.stop("you pressed Stop")
        self.assertEqual(
            srv.turn_stopped_message(control), "Turn stopped: you pressed Stop"
        )

    def test_closing_the_chat_says_so(self):
        control = srv.TurnControl()
        control.stop("this chat was closed")
        self.assertIn("this chat was closed", srv.turn_stopped_message(control))

    def test_a_ceiling_says_which_ceiling(self):
        control = srv.TurnControl()
        control.stop("the 20 minute ceiling was reached")
        self.assertIn("20 minute", srv.turn_stopped_message(control))

    def test_the_first_reason_is_not_overwritten_by_a_later_bare_stop(self):
        # Stopping twice is normal: the ceiling fires, then teardown stops it
        # again. The reason that matters is the FIRST one.
        control = srv.TurnControl()
        control.stop("the 20 minute ceiling was reached")
        control.stop()
        self.assertIn("ceiling", srv.turn_stopped_message(control))

    def test_an_unexplained_stop_still_reads_as_a_sentence(self):
        control = srv.TurnControl()
        control.stop()
        self.assertEqual(srv.turn_stopped_message(control), "Turn stopped.")

    def test_no_bare_stop_message_is_left_in_the_source(self):
        source = open(
            os.path.join(
                os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                "crews_server.py",
            ),
            encoding="utf-8",
        ).read()
        self.assertNotIn('RuntimeError("Turn stopped.")', source)

    def test_every_caller_gives_a_reason(self):
        source = open(
            os.path.join(
                os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                "crews_server.py",
            ),
            encoding="utf-8",
        ).read()
        self.assertIn('control.stop("you pressed Stop")', source)
        self.assertIn('control.stop("this chat was closed")', source)
        self.assertIn("control.stop(reason)", source)


if __name__ == "__main__":
    unittest.main()
