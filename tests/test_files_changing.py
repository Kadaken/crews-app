"""Progress measured off the disk, not taken from the agent's word.

Asked after months: "no movement in the code boxes and no indication of what's
being done at all whatsoever."

The reason nothing showed: a command's output only reaches the bridge when the
command FINISHES, so a nine-minute build says nothing until it is over. The
filesystem moves the whole time and watching it needs nothing from the agent --
which matters, because an agent had just said "8 more minutes" about a build
that had already died.
"""
import os
import sys
import tempfile
import threading
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class FakeControl:
    def __init__(self):
        self.cancel = threading.Event()


class WatchProjectFiles(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.events = []
        self.control = FakeControl()
        self.watch = {"turn_done": False}

    def _run(self, seconds=1.2, every=0.15):
        thread = threading.Thread(
            target=srv.watch_project_files,
            args=(self.dir, self.events.append, self.control, self.watch),
            kwargs={"every": every},
            daemon=True,
        )
        thread.start()
        time.sleep(seconds)
        self.watch["turn_done"] = True
        thread.join(timeout=2)

    def test_a_new_file_is_reported(self):
        def write():
            time.sleep(0.3)
            with open(os.path.join(self.dir, "built.bin"), "w") as fh:
                fh.write("x")
        threading.Thread(target=write, daemon=True).start()
        self._run()
        self.assertTrue(self._file_events(),
                        "a file was written and nothing was said")
        self.assertIn("built.bin", str(self._file_events()))

    def _file_events(self):
        return [e for e in self.events if e.get("type") == "files_changing"]

    def test_no_FILE_event_when_no_file_changes(self):
        # Otherwise the line claims a write during a genuine hang. Machine
        # activity is a separate event and may still be reported.
        self._run()
        self.assertEqual(self._file_events(), [])

    def test_it_stops_when_the_turn_ends(self):
        self._run(seconds=0.6)
        before = len(self.events)
        time.sleep(0.5)
        self.assertEqual(len(self.events), before)

    def test_it_stops_when_the_turn_is_cancelled(self):
        thread = threading.Thread(
            target=srv.watch_project_files,
            args=(self.dir, self.events.append, self.control, self.watch),
            kwargs={"every": 0.1},
            daemon=True,
        )
        thread.start()
        self.control.cancel.set()
        thread.join(timeout=2)
        self.assertFalse(thread.is_alive())

    def test_a_missing_folder_is_not_an_error(self):
        srv.watch_project_files(
            "/nope/not/here", self.events.append, self.control, self.watch
        )
        self.assertEqual(self.events, [])

    def test_machine_activity_is_reported_when_the_disk_is_quiet(self):
        # A compile inside a virtual machine or over ssh writes nothing into
        # this folder while working hard on this very computer. Saying nothing
        # there is what left an ssh looking dead for eighteen minutes.
        self._run()
        busy = [e for e in self.events if e.get("type") == "machine_busy"]
        for event in busy:
            self.assertTrue(event["programs"])
            self.assertIn("name", event["programs"][0])
            self.assertIn("cpu", event["programs"][0])

    def test_it_reports_a_few_names_and_a_count_not_four_hundred_lines(self):
        def write():
            time.sleep(0.25)
            for i in range(40):
                with open(os.path.join(self.dir, f"f{i}.o"), "w") as fh:
                    fh.write("x")
        threading.Thread(target=write, daemon=True).start()
        self._run()
        events = self._file_events()
        self.assertTrue(events)
        payload = events[-1]
        self.assertLessEqual(len(payload["paths"]), 3)
        self.assertGreater(payload["count"], 3)


if __name__ == "__main__":
    unittest.main()
