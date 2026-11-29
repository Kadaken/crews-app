"""A background job row never gets stuck reading "still running" forever.

Reproduced 2026-09-08, live: a job named "codeop-4.AppImage", created
22:37:22, was still shown "still running - 11h48m" at 10:26 the next
morning. A thread dump of the actual running bridge process proved the
watcher for that job was gone -- not hung, not polling, just gone -- and the
job's own record was untouched since the second it was created: same status
("running"), same note ("started by the agent and still running"), same
timestamps. Nothing had ever spoken again.

Root cause: `_watch_detached_command`'s process check
(`_detached_command_running`) can return None for "cannot tell" (the pgrep
call itself failed, or timed out under load -- plausible that night, with a
Windows build, a Linux build and a Godot process all running at once). Two
places in the watcher treated None as a silent `return` with no update of
any kind, at the very top and inside the poll loop. A third path -- the
process never appearing within its timeout -- updated the note but never
changed the status, so the row still read "still running" anyway.

None of these are guesses about what finished; they are honesty about what
Crews no longer knows. All three now say so, and stop claiming "running".
"""
import json
import os
import shutil
import sys
import tempfile
import threading
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class DetachedWatchNeverDiesSilently(unittest.TestCase):
    def setUp(self):
        self._dir = tempfile.mkdtemp()
        self._old_sess_dir = srv.SESS_DIR
        self._old_jobs_path = srv.WORKER_JOBS_PATH
        self._old_debug = srv.DEBUG_LOG_FILE
        self._old_checker = srv._detached_command_running
        srv.SESS_DIR = self._dir
        srv.WORKER_JOBS_PATH = os.path.join(self._dir, "worker-jobs.json")
        srv.DEBUG_LOG_FILE = os.path.join(self._dir, "debug.jsonl")

    def tearDown(self):
        srv.SESS_DIR = self._old_sess_dir
        srv.WORKER_JOBS_PATH = self._old_jobs_path
        srv.DEBUG_LOG_FILE = self._old_debug
        srv._detached_command_running = self._old_checker
        shutil.rmtree(self._dir, ignore_errors=True)

    def _job(self, program="/home/example-user/.local/bin/codeop-4.AppImage"):
        srv.save_session({"id": "sess-1", "title": "codeop 1", "turns": []})
        return srv.create_background_worker_job(
            "sess-1",
            title=os.path.basename(program),
            note="started by the agent and still running",
            status="running",
            program=program,
        )

    def _wait_for(self, job_id, predicate, timeout=5.0):
        deadline = time.monotonic() + timeout
        job = None
        while time.monotonic() < deadline:
            job = next(
                (j for j in srv.load_worker_jobs() if j.get("id") == job_id),
                None,
            )
            if job and predicate(job):
                return job
            time.sleep(0.02)
        self.fail(f"job never reached the expected state: {job}")

    def test_a_process_check_that_fails_immediately_is_never_silent(self):
        job = self._job()
        srv._detached_command_running = lambda program: None
        srv._watch_detached_command("sess-1", job["id"], job["program"])
        updated = self._wait_for(
            job["id"], lambda j: j["status"] != "running"
        )
        self.assertEqual(updated["status"], "interrupted")
        self.assertIn("could not tell", updated["note"])
        self.assertIn("check the shell yourself", updated["note"])

    def test_a_process_check_that_fails_mid_watch_is_never_silent(self):
        job = self._job()
        calls = {"n": 0}

        def flaky(program):
            calls["n"] += 1
            return True if calls["n"] == 1 else None

        srv._detached_command_running = flaky
        srv._watch_detached_command(
            "sess-1", job["id"], job["program"], poll_seconds=0.01
        )
        updated = self._wait_for(
            job["id"], lambda j: j["status"] != "running"
        )
        self.assertEqual(updated["status"], "interrupted")
        self.assertIn("lost the ability to check", updated["note"])

    def test_never_appearing_also_stops_claiming_it_is_running(self):
        job = self._job()
        srv._detached_command_running = lambda program: False
        srv._watch_detached_command(
            "sess-1",
            job["id"],
            job["program"],
            poll_seconds=0.01,
            appear_timeout=0.03,
        )
        updated = self._wait_for(
            job["id"], lambda j: j["status"] != "running"
        )
        self.assertEqual(updated["status"], "interrupted")
        self.assertIn("never seen running", updated["note"])
        # And the app's own "is this still active" rule must agree.
        self.assertFalse(srv._is_worker_job_active(updated["status"]))

    def test_a_job_that_genuinely_finishes_is_still_marked_completed(self):
        # The fix must not turn an honest completion into an "interrupted".
        job = self._job()
        state = {"n": 0}

        def finishes(program):
            state["n"] += 1
            return state["n"] <= 2  # running twice, then gone

        srv._detached_command_running = finishes
        srv.DETACHED_QUIET_SECONDS = 0
        srv._watch_detached_command(
            "sess-1", job["id"], job["program"], poll_seconds=0.01
        )
        updated = self._wait_for(
            job["id"], lambda j: j["status"] != "running"
        )
        self.assertEqual(updated["status"], "completed")


if __name__ == "__main__":
    unittest.main()
