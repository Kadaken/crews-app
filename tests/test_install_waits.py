"""Installing while a turn is running finishes the job by itself.

The installer refused to restart the bridge while a turn was live -- correct,
restarting kills the turn -- and then told the owner to run the whole thing
again later. Asked, fairly: "why am I running an install thing, why can't you
do it for me?"

It now queues the restart and does it the moment the turn ends.
"""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def installer():
    with open(os.path.join(ROOT, "install-native.sh"), encoding="utf-8") as fh:
        return fh.read()


class WaitsThenFinishes(unittest.TestCase):
    def test_it_no_longer_asks_the_owner_to_run_it_again(self):
        text = installer()
        self.assertNotIn("then run this again", text)
        self.assertIn("Nothing for you to do", text)

    def test_it_queues_a_restart_instead(self):
        text = installer()
        self.assertIn("restart is queued", text)
        self.assertIn("crews-restart-when-idle", text)

    def test_it_still_refuses_to_kill_a_running_turn(self):
        # The guard that made this necessary must survive the fix.
        text = installer()
        self.assertIn("NOT restarted", text)
        self.assertIn("/turn/active", text)

    def test_only_one_watcher_can_be_waiting(self):
        # Two installs while a turn runs must not leave two processes racing
        # to restart the same service.
        text = installer()
        self.assertIn("ALREADY queued", text)
        self.assertIn('kill -0 "$(cat "$watcher.pid"', text)

    def test_the_watcher_requires_several_idle_readings(self):
        # A turn starting a moment after another ends must not be killed by a
        # restart that lands a second later.
        text = installer()
        self.assertIn('[ "$idle" -ge 4 ]', text)

    def test_the_watcher_gives_up_rather_than_waiting_forever(self):
        text = installer()
        self.assertTrue(
            re.search(r"for _ in \$\(seq 1 \d+\)", text),
            "the watcher would wait indefinitely",
        )

    def test_forcing_it_is_still_possible(self):
        self.assertIn("CREWS_INSTALL_FORCE", installer())


if __name__ == "__main__":
    unittest.main()
