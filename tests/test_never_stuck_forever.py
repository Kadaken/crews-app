"""A turn is never ENDED on his behalf. It is always SAID.

This file used to assert the opposite -- two ceilings that killed a silent
turn -- written after sixteen minutes of a red bar: "is it stuck? is it
working?"

Reversed deliberately on 2026-09-03: "I want exactly how it works in terminal
to be how it works in crews. no possible hanging or stopping make that happen
no matter what."

A terminal never ends a turn for you. It sits there and you decide. The
ambiguity the old ceilings were solving is real, and it is solved the other
way now: the turn keeps running and Crews says, out loud and on repeat, that
there has been no output for N seconds and Stop will end it. Nothing is
hidden and nothing is decided for him.

The thresholds stay -- they are when to SPEAK now, not when to kill.
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


def source():
    with open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8") as fh:
        return fh.read()


class WorkingIsNeverCutOff(unittest.TestCase):
    """A turn that is WORKING is never ended for him -- however quiet it is.

    The ten-minute silence kill would have ended a thirteen-minute build. A
    quiet compile and a dead process look identical from outside, and Crews used
    to guess. It says now, and keeps waiting.
    """

    def test_silence_never_ends_a_turn(self):
        text = source()
        for gone in (
            '_watch["killed"] = "stall"',
            '_watch["killed"] = "background_idle"',
            "stopped producing output and was ended automatically",
        ):
            self.assertNotIn(gone, text, gone)

    def test_silence_is_said_out_loud_instead(self):
        text = source()
        self.assertIn("press Stop to end it", text)
        self.assertIn("if control.cancel.is_set():", text)


class ATurnThatNEVERSTARTEDIsEnded(unittest.TestCase):
    """The one real hang, and the only thing still killed automatically.

    Nothing at all has arrived -- not a token, not a tool call -- so the turn
    never began. That is dead rather than slow, and it blocks everything queued
    behind it. "I want it to work and tell me when it's working, and I don't
    want it to hang ever no matter what."
    """

    def test_it_ends_a_turn_that_produced_nothing_at_all(self):
        text = source()
        self.assertIn('_watch["never_started"] = True', text)
        self.assertIn("this turn never started", text)

    def test_it_says_so_rather_than_dying_quietly(self):
        text = source()
        self.assertIn("Ending it so it stops ", text)
        self.assertIn("Send it again", text)

    def test_only_the_startup_case_can_do_it(self):
        text = source()
        start = text.index("def _stall_watchdog(")
        block = text[start : text.index("threading.Thread(target=_stall_watchdog", start)]
        # Exactly one kill path survives, and it is guarded by init_seen.
        self.assertEqual(block.count("process.terminate()"), 1)
        killer = block.index("process.terminate()")
        guard = block.rindex('not _watch["init_seen"]', 0, killer)
        self.assertGreater(guard, 0)

    def test_a_session_that_never_started_is_not_resumed(self):
        # Its id maps to nothing, so every retry would fail the same way.
        text = source()
        self.assertIn('backend.pop("session_id", None)', text)


class TheWatchdogItselfCannotDieSilently(unittest.TestCase):
    """2026-09-10 audit fix #2: this is the ONE mechanism that can end a
    truly hung turn. It used to have zero exception handling anywhere in
    its body -- a malformed pending-permission entry, or a socket write
    racing the main thread's own write to the same connection (a risk the
    code's own comments already flagged), killed this thread outright with
    no trace, leaving the turn stuck "Working..." forever because the one
    thing that could have ended it was gone.
    """

    def _loop_block(self):
        text = source()
        start = text.index("def _stall_watchdog(")
        end = text.index("threading.Thread(target=_stall_watchdog", start)
        return text[start:end]

    def test_the_loop_body_is_wrapped_in_a_try(self):
        block = self._loop_block()
        while_start = block.index("while (")
        body_start = block.index("):", while_start) + 2
        # The very next non-blank line after the while's own condition must
        # open the try -- not some code that can still throw unguarded.
        rest = block[body_start:].lstrip("\n")
        self.assertTrue(rest.lstrip().startswith("try:"), rest[:80])

    def test_an_exception_is_logged_and_the_loop_keeps_going(self):
        block = self._loop_block()
        self.assertIn("except Exception as error:", block)
        self.assertIn('"stall_watchdog_error"', block)
        # It must sleep and let the while re-evaluate, not re-raise or return.
        except_start = block.index("except Exception as error:")
        except_body = block[except_start:]
        self.assertIn("time.sleep(4)", except_body[:900])
        self.assertNotIn("raise", except_body[:900])


class SilenceIsStillSaidOutLoud(unittest.TestCase):
    """The ambiguity is what mattered, and it is still answered -- by talking,
    not by killing."""

    def test_the_thresholds_survive_as_when_to_speak(self):
        self.assertGreater(srv.CLAUDE_STALL_HARD, 0)
        self.assertGreater(srv.CLAUDE_BACKGROUND_IDLE_TIMEOUT, 0)
        self.assertGreater(srv.CLAUDE_INIT_TIMEOUT, 0)

    def test_a_notice_repeats_rather_than_being_said_once(self):
        # It warned ONCE and went quiet, so a turn parked on a 30-minute task
        # showed one line and then nothing for 28 minutes.
        self.assertGreater(srv.CLAUDE_STALL_REWARN, 0)
        text = source()
        self.assertIn('now - _watch["stall_said"] > CLAUDE_STALL_REWARN', text)
        self.assertIn('now - _watch["idle_said"] > CLAUDE_STALL_REWARN', text)

    def test_background_idle_is_still_measured(self):
        timeout = srv.CLAUDE_BACKGROUND_IDLE_TIMEOUT
        self.assertFalse(srv.claude_background_idle_timed_out(0, timeout + 60))
        self.assertTrue(srv.claude_background_idle_timed_out(1, timeout + 60))
        self.assertFalse(srv.claude_background_idle_timed_out(1, timeout - 60))

    def test_bad_input_never_reads_as_stuck(self):
        self.assertFalse(srv.claude_background_idle_timed_out(None, None))
        self.assertFalse(srv.claude_background_idle_timed_out("two", "soon"))

    def test_the_stall_notice_still_names_what_it_is_waiting_on(self):
        text = source()
        self.assertIn('"deadline_seconds"', text)
        self.assertIn('"background_pending"', text)
        self.assertIn('"waiting_on"', text)

    def test_an_unanswered_permission_is_never_treated_as_silence(self):
        # It may sit for hours overnight, by design.
        text = source()
        self.assertIn("if pending_permissions_for(workbench_id):", text)


if __name__ == "__main__":
    unittest.main()
