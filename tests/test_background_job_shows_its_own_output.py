"""A turn waiting on a background job shows what the JOB is doing.

Seen 2026-09-08: an agent started a CI watch in the background and answered.
For the next thirteen minutes the pane said "no output for N min. Press Stop
to end it." The watch was writing a line every thirty seconds. The silence
was between the CLI and Crews, not in the job, and the owner could not tell a
working turn from a dead one -- so he pressed Stop on working turns.

The job's output file is the one thing that can tell them apart.
"""
import os
import shutil
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as server  # noqa: E402


class TheFileIsRemembered(unittest.TestCase):
    RESULT = (
        "Command running in background with ID: b91sg6loz. Output is being "
        "written to: /tmp/claude-1000/x/tasks/b91sg6loz.output. You will be "
        "notified when it completes."
    )

    def test_a_backgrounded_command_names_its_file(self):
        self.assertEqual(
            server.background_output_file(self.RESULT),
            ("b91sg6loz", "/tmp/claude-1000/x/tasks/b91sg6loz.output"),
        )

    def test_an_ordinary_result_names_nothing(self):
        self.assertIsNone(server.background_output_file("pushed\n"))
        self.assertIsNone(server.background_output_file(""))

    def test_text_is_read_from_either_block_shape(self):
        as_text = {"type": "tool_result", "content": self.RESULT}
        as_list = {
            "type": "tool_result",
            "content": [{"type": "text", "text": self.RESULT}],
        }
        for block in (as_text, as_list):
            self.assertEqual(
                server.background_output_file(server.tool_result_text(block))[0],
                "b91sg6loz",
            )


class TheJobSpeaksForItself(unittest.TestCase):
    def setUp(self):
        self._dir = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self._dir, ignore_errors=True)

    def _file(self, name, text, age_seconds=0):
        path = os.path.join(self._dir, name)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(text)
        stamp = 1_700_000_000
        os.utime(path, (stamp, stamp))
        return path, stamp + age_seconds

    def test_a_working_job_shows_its_last_line_and_when_it_moved(self):
        path, now = self._file("w.output", "21:02:10 in_progress\n21:02:40 in_progress\n", 12)
        line = server.background_job_liveness({"CI watch": path}, now=now)
        self.assertIn('CI watch last wrote "21:02:40 in_progress" 12s ago', line)

    def test_a_quiet_job_is_reported_in_minutes(self):
        path, now = self._file("q.output", "run: 3429\n", 13 * 60 + 5)
        line = server.background_job_liveness({"b91": path}, now=now)
        self.assertIn("13 min ago", line)
        self.assertIn('"run: 3429"', line)

    def test_an_empty_file_says_so_rather_than_guessing(self):
        path, now = self._file("e.output", "", 40)
        line = server.background_job_liveness({"b91": path}, now=now)
        self.assertIn("written nothing yet", line)

    def test_a_missing_file_says_nothing_at_all(self):
        self.assertEqual(
            server.background_job_liveness({"b91": os.path.join(self._dir, "gone")}),
            "",
        )
        self.assertEqual(server.background_job_liveness({}), "")
        self.assertEqual(server.background_job_liveness(None), "")

    def test_a_long_last_line_is_cut_to_one_line(self):
        path, now = self._file("l.output", "x" * 500 + "\n", 1)
        line = server.background_job_liveness({"b91": path}, now=now)
        self.assertLess(len(line), 160)
        self.assertIn("…", line)


if __name__ == "__main__":
    unittest.main()
