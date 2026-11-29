"""Crews says when it is running older code than what is installed.

The single biggest waster of 2026-09-03. Every install queues its bridge
restart while a turn is running -- correctly, so a build is never killed -- but
nothing on the machine said so. Fixes landed at 17:20, 19:45, 20:25 and only
started running at 20:45, and in between the same bugs kept being reported and
re-investigated:

  "did we already solve this?"  "didn't we fix this from ever happening?"

`/health` made it worse by reporting the version on DISK, so it answered 4.15.2
while the process was 4.15.1.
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


class TheVersionReportedIsTheOneRunning(unittest.TestCase):
    def test_health_reports_the_running_version(self):
        payload = srv.public_health_payload()
        self.assertEqual(payload["version"], srv.running_app_version())

    def test_health_stays_minimal_because_it_is_unauthenticated(self):
        # Whether an update is waiting belongs on the authenticated poll. This
        # endpoint discloses identity and version, and nothing more.
        self.assertEqual(
            set(srv.public_health_payload()), {"ok", "app", "version"}
        )

    def test_the_running_version_is_pinned_before_an_install_can_move_it(self):
        text = source()
        self.assertIn("_RUNNING_APP_VERSION", text)
        start = text.index("def main():")
        self.assertIn("running_app_version()", text[start : start + 300])

    def test_it_is_read_once_not_re_read(self):
        first = srv.running_app_version()
        self.assertEqual(first, srv.running_app_version())


class TheAppIsToldToo(unittest.TestCase):
    def test_the_flag_rides_the_poll_the_app_already_makes(self):
        text = source()
        self.assertIn('"restart_pending": installed_app_version()', text)
        self.assertIn('"running_version": running_app_version()', text)

    def test_the_app_says_it_out_loud(self):
        with open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ) as fh:
            app = fh.read()
        self.assertIn("An update is installed but not running yet", app)
        self.assertIn("Behaviour you see now is the ", app)
        self.assertIn("bridgeRestartPending", app)


if __name__ == "__main__":
    unittest.main()
