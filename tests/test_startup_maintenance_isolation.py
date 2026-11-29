"""2026-09-10 audit fix #5: a bad startup repair used to silently skip
watcher recovery.

`_run_startup_maintenance` runs five independent housekeeping passes over
every stored session. They used to share ONE try/except, so the first one
throwing (a single malformed session file is enough) silently skipped
everything after it -- including `resume_detached_watchers`, the exact fix
for the "stuck 'still running' forever" bug, on exactly the kind of restart
it exists to protect. Each pass now gets its own try/except.
"""
import os
import sys
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as server  # noqa: E402


class StartupMaintenanceIsolationTests(unittest.TestCase):
    def _run_with_one_failing(self, failing_name):
        calls = []

        def make_stub(name):
            def stub(*args, **kwargs):
                calls.append(name)
                if name == failing_name:
                    raise RuntimeError(f"{name} blew up")
                return 0
            return stub

        names = [
            "reconcile_orphaned_turns",
            "repair_inflated_claude_contexts",
            "repair_cumulative_claude_costs",
            "resume_detached_watchers",
            "sync_owned_codex_threads_for_terminal",
        ]
        patches = {name: make_stub(name) for name in names}
        with mock.patch.object(server, "start_turn_limit_sweeper", lambda: None), \
                mock.patch.object(server, "reconcile_orphaned_turns", patches["reconcile_orphaned_turns"]), \
                mock.patch.object(server, "repair_inflated_claude_contexts", patches["repair_inflated_claude_contexts"]), \
                mock.patch.object(server, "repair_cumulative_claude_costs", patches["repair_cumulative_claude_costs"]), \
                mock.patch.object(server, "resume_detached_watchers", patches["resume_detached_watchers"]), \
                mock.patch.object(server, "sync_owned_codex_threads_for_terminal", patches["sync_owned_codex_threads_for_terminal"]):
            server._run_startup_maintenance()
        return calls

    def test_the_first_pass_failing_does_not_block_the_other_four(self):
        calls = self._run_with_one_failing("reconcile_orphaned_turns")
        self.assertEqual(
            calls,
            [
                "reconcile_orphaned_turns",
                "repair_inflated_claude_contexts",
                "repair_cumulative_claude_costs",
                "resume_detached_watchers",
                "sync_owned_codex_threads_for_terminal",
            ],
        )

    def test_a_middle_pass_failing_still_lets_watcher_recovery_run(self):
        # This is the exact reported failure: repair_inflated_claude_contexts
        # (or repair_cumulative_claude_costs) throwing used to skip
        # resume_detached_watchers entirely.
        calls = self._run_with_one_failing("repair_inflated_claude_contexts")
        self.assertIn("resume_detached_watchers", calls)
        self.assertIn("sync_owned_codex_threads_for_terminal", calls)

    def test_every_pass_still_runs_when_all_are_healthy(self):
        calls = self._run_with_one_failing("nothing-matches-this-name")
        self.assertEqual(len(calls), 5)


if __name__ == "__main__":
    unittest.main()
