"""How long a command takes, measured rather than guessed.

Asked directly: "obviously it gives me an ETA for a Windows build, so it knows
how long it'll take. Is that just an estimate?" It was. The turn-level bar
compares a running turn to other turns in the same conversation, which answers
"is this unusual" and nothing about builds, and the "5 to 10 minutes" in a
reply is the agent writing prose.

The bridge sees a tool_use and its matching tool_result, so every command can
be timed exactly. Time them, group them by shape, and a command that has run
before can say what it costs.
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class Shape(unittest.TestCase):
    def test_different_jobs_do_not_share_a_history(self):
        self.assertNotEqual(
            srv.command_shape("flutter build linux --release"),
            srv.command_shape("flutter build windows --release"),
        )

    def test_the_same_job_with_different_arguments_does(self):
        # Otherwise every run is its own history of one, which is no history.
        self.assertEqual(
            srv.command_shape("sed -n '40,60p' /home/a/one.dart"),
            srv.command_shape("sed -n '90,120p' /other/two.py"),
        )

    def test_a_leading_cd_is_not_the_job(self):
        # Without this every such command shaped as "cd &&", lumping a five
        # second directory change in with a nine minute build.
        self.assertEqual(
            srv.command_shape("cd app && flutter test --no-pub"),
            srv.command_shape("flutter test --no-pub"),
        )

    def test_a_script_is_the_job_even_though_its_name_has_a_dot(self):
        shape = srv.command_shape("cd ~/proj && ./package-release.sh 4.10.0")
        self.assertIn("package-release.sh", shape)
        self.assertEqual(
            shape, srv.command_shape("cd /elsewhere && ./package-release.sh 4.9.0")
        )

    def test_nothing_in_means_nothing_out(self):
        self.assertEqual(srv.command_shape(""), "")
        self.assertEqual(srv.command_shape(None), "")


class WhatItWillSay(unittest.TestCase):
    def setUp(self):
        self._saved = dict(srv._COMMAND_TIMES_CACHE)
        srv._COMMAND_TIMES_CACHE["loaded"] = True
        srv._COMMAND_TIMES_CACHE["data"] = {}

    def tearDown(self):
        srv._COMMAND_TIMES_CACHE.clear()
        srv._COMMAND_TIMES_CACHE.update(self._saved)

    def _seed(self, command, seconds_list):
        srv._COMMAND_TIMES_CACHE["data"][srv.command_shape(command)] = list(
            seconds_list
        )

    def test_a_command_never_seen_says_nothing(self):
        self.assertEqual(srv.expected_command_seconds("flutter build linux"), 0.0)

    def test_one_or_two_runs_is_not_a_measurement(self):
        # A bar drawn from a single sample is a guess wearing a measurement's
        # clothes.
        self._seed("flutter build linux --release", [300])
        self.assertEqual(
            srv.expected_command_seconds("flutter build linux --release"), 0.0
        )
        self._seed("flutter build linux --release", [300, 310])
        self.assertEqual(
            srv.expected_command_seconds("flutter build linux --release"), 0.0
        )

    def test_a_quick_command_never_gets_a_bar(self):
        # Asked for: the bar should exist only for something that will
        # definitely take more than a minute.
        self._seed("git status", [0.4, 0.5, 0.6, 0.5])
        self.assertEqual(srv.expected_command_seconds("git status"), 0.0)

    def test_a_reliably_slow_command_reports_its_median(self):
        self._seed("flutter build linux --release", [240, 250, 260, 900])
        # The median, not the mean: one bad run must not move it far.
        self.assertEqual(
            srv.expected_command_seconds("flutter build linux --release"), 260.0
        )

    def test_recording_keeps_only_the_recent_runs(self):
        for i in range(20):
            srv.record_command_time("flutter build linux --release", 100 + i)
        runs = srv._COMMAND_TIMES_CACHE["data"][
            srv.command_shape("flutter build linux --release")
        ]
        self.assertLessEqual(len(runs), 12,
                             "a machine getting faster would never show it")

    def test_a_nonsense_duration_is_ignored(self):
        srv.record_command_time("flutter build linux --release", -5)
        srv.record_command_time("flutter build linux --release", "soon")
        self.assertNotIn(
            srv.command_shape("flutter build linux --release"),
            srv._COMMAND_TIMES_CACHE["data"],
        )


class Plumbing(unittest.TestCase):
    def test_both_ends_of_a_command_are_wired(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("_command_started[started_id]", source)
        self.assertIn("record_command_time(", source)
        # And the app is told, so a countdown stops when the command does.
        self.assertIn('"kind": "command_done"', source)
        self.assertIn('tool_event["expected_seconds"]', source)


if __name__ == "__main__":
    unittest.main()
