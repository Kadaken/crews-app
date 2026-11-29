"""Heavy startup work must not steal the app's opening requests.

On 25 August the workbench opened showing no projects at all, while its own
file tree sat there proving the folder was fine. The project list had been
asked for and had taken 52.7 seconds; the same call took 0.01 once the machine
was quiet. Two background jobs read hundreds of megabytes, Python threads share
one interpreter, and a fixed few-second delay dropped them straight into the
opening burst.
"""
import sys
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402


class StartupQuietTests(unittest.TestCase):
    def setUp(self):
        server._LAST_REQUEST_AT = 0.0

    def test_a_served_request_marks_the_clock(self):
        server.note_request_served()
        self.assertLess(server._seconds_since_last_request(), 1.0)

    def test_before_any_request_it_is_treated_as_quiet(self):
        # Nothing has been asked for yet, so there is nothing to starve.
        self.assertEqual(server._seconds_since_last_request(), float("inf"))

    def test_work_waits_while_requests_keep_arriving(self):
        ran = []
        server.note_request_served()
        server._start_background_work_after(
            0.05, lambda: ran.append(time.monotonic()), quiet_for=0.6, give_up_after=5
        )
        # Keep asking for things, as the app does when it opens.
        for _ in range(6):
            server.note_request_served()
            time.sleep(0.1)
        self.assertEqual(ran, [], "the work started while requests were still arriving")
        time.sleep(1.2)
        self.assertEqual(len(ran), 1, "the work never started once things went quiet")

    def test_a_machine_that_never_goes_quiet_still_gets_its_housekeeping(self):
        ran = []
        server._start_background_work_after(
            0.05, lambda: ran.append(1), quiet_for=30.0, give_up_after=0.6
        )
        for _ in range(10):
            server.note_request_served()
            time.sleep(0.1)
        time.sleep(0.6)
        self.assertEqual(len(ran), 1, "housekeeping was deferred for ever")


if __name__ == "__main__":
    unittest.main()
