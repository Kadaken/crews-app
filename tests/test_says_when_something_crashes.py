"""Crews says when something on this machine dies.

It watched nothing. Its OWN five SIGSEGVs of 2026-08-05 were found by hand
days later, and the SIGABRT of 08-07 is still unexplained because nothing
captured the sender while the evidence was there.

The information was on the machine the whole time -- systemd keeps it. Taken
from Omarchy 4, which briefs an agent on a crash; this only REPORTS, because
what a crash means is his call and a turn spent on every wireplumber restart
would be worse than the silence it replaces.
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class ItReadsTheMachinesOwnRecord(unittest.TestCase):
    def test_a_crash_line_is_parsed_into_its_parts(self):
        crashes = srv.recent_crashes(limit=5)
        if not crashes:
            self.skipTest("no coredumps recorded on this machine")
        for crash in crashes:
            self.assertTrue(crash["program"].startswith("/"), crash)
            self.assertTrue(crash["pid"].isdigit(), crash)
            self.assertIn("SIG", crash["signal"])

    def test_the_headline_is_plain_words(self):
        line = srv.crash_headline(
            {
                "program": "/usr/bin/wireplumber",
                "signal": "SIGSEGV",
                "when": "Thu 2026-09-03 19:43:09 EDT",
                "pid": "3968077",
            }
        )
        self.assertIn("wireplumber", line)
        self.assertIn("crashed reading memory it does not own", line)
        self.assertNotIn("SIGSEGV", line)
        self.assertIn("3968077", line)

    def test_an_unknown_signal_still_says_something_true(self):
        line = srv.crash_headline(
            {"program": "/x/y", "signal": "SIGXYZ", "when": "now", "pid": "1"}
        )
        self.assertIn("stopped with SIGXYZ", line)


class ItOnlyReportsWhatIsNew(unittest.TestCase):
    def test_history_is_not_news(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn(
            "# Everything already on the list at startup is history, not news.",
            source,
        )
        self.assertIn("def unreported_crashes(", source)

    def test_it_reports_and_does_not_act(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        start = source.index("def _watch_crashes_forever(")
        block = source[start : start + 1400]
        self.assertIn("It reports; it does not brief an agent", block)
        # No turn is started, and nothing is run.
        self.assertNotIn("run_turn", block)
        self.assertNotIn("subprocess.Popen", block)

    def test_it_rides_the_poll_the_app_already_makes(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('"crashes": [', source)

    def test_the_app_shows_it(self):
        with open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ) as fh:
            app = fh.read()
        self.assertIn("machineCrashes", app)
        self.assertIn("_machineCrashes", app)


class ItGoesAwayWhenItHasBeenRead(unittest.TestCase):
    """Reported 2026-09-08: "This won't go away."

    Notices lived in memory with no way to acknowledge one, so a crash from
    two days earlier was still on screen. Dismissing removes it and the id
    stays remembered, so the next poll must not bring it back.
    """

    def setUp(self):
        self._saved = list(srv._CRASH_NOTICES)
        srv._CRASH_NOTICES[:] = [
            {
                "id": "111:Mon 2026-09-07 20:36:14 EDT",
                "when": "Mon 2026-09-07 20:36:14 EDT",
                "pid": "111",
                "signal": "SIGSEGV",
                "program": "/usr/bin/realityfactory_linux",
            },
            {
                "id": "222:Sun 2026-09-06 22:18:20 EDT",
                "when": "Sun 2026-09-06 22:18:20 EDT",
                "pid": "222",
                "signal": "SIGSEGV",
                "program": "/usr/bin/codeop",
            },
        ]

    def tearDown(self):
        srv._CRASH_NOTICES[:] = self._saved

    def test_dismissing_one_removes_only_that_one(self):
        self.assertTrue(srv.dismiss_crash("111:Mon 2026-09-07 20:36:14 EDT"))
        left = [crash["id"] for crash in srv._crash_notices()]
        self.assertEqual(left, ["222:Sun 2026-09-06 22:18:20 EDT"])

    def test_dismissing_something_unknown_says_no_rather_than_lying(self):
        self.assertFalse(srv.dismiss_crash("no-such-crash"))
        self.assertFalse(srv.dismiss_crash(""))
        self.assertEqual(len(srv._crash_notices()), 2)

    def test_clearing_them_all_takes_one_press(self):
        # They arrive in runs: four of the six on screen were the same program
        # dying four times, which is four clicks for one piece of news.
        self.assertEqual(srv.dismiss_all_crashes(), 2)
        self.assertEqual(srv._crash_notices(), [])
        # And clearing an already-empty list is honest about having done
        # nothing, rather than reporting a success it did not have.
        self.assertEqual(srv.dismiss_all_crashes(), 0)

    def test_the_poll_sends_an_id_so_it_can_be_dismissed(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('if parsed.path == "/machine/crash/seen":', source)
        self.assertIn('"text": crash_headline(crash),', source)

    def test_one_route_does_both(self):
        # One way to do a job: the same endpoint takes an id or `all`.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('if request.get("all") is True:', source)
        self.assertNotIn("/machine/crash/seen-all", source)

    def test_the_app_offers_the_close(self):
        with open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ) as fh:
            app = fh.read()
        self.assertIn("onDismissCrash", app)
        self.assertIn("_dismissMachineCrash", app)
        # Clear-all only appears when there is more than one to clear.
        self.assertIn("widget.machineCrashes.length > 1", app)
        self.assertIn("_dismissAllMachineCrashes", app)
        with open(
            os.path.join(ROOT, "app", "lib", "bridge.dart"), encoding="utf-8"
        ) as fh:
            bridge = fh.read()
        self.assertIn("/machine/crash/seen", bridge)


if __name__ == "__main__":
    unittest.main()
