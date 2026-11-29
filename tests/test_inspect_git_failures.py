"""BUILD 42 -- commands._git_diff must never turn a failed Git process
(fatal/usage output, a missing HEAD, a killed comparison) into file rows
or diff content just because ok_status/ok_diff were computed and ignored.
Exercises the REAL registered /project/git-diff handler with a real
temporary project/session and injected read-only Git failures.
"""
import os
import subprocess
import sys
import tempfile
import unittest
import urllib.parse
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402
import commands  # noqa: E402


class _RecordingHandler:
    def __init__(self):
        self.status = None
        self.payload = None

    def _json(self, status, payload):
        self.status = status
        self.payload = payload


class InspectGitDiffFailureTests(unittest.TestCase):
    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        self.addCleanup(self._tempdir.cleanup)
        self.root = Path(self._tempdir.name)
        self.sessions = self.root / "sessions"
        self.sessions.mkdir()
        self.project = self.root / "project"
        self.project.mkdir()

        self._old_config_file = server.CONFIG_FILE
        self._old_sess_dir = server.SESS_DIR
        server.CONFIG_FILE = str(self.root / "config.json")
        server.SESS_DIR = str(self.sessions)
        self.addCleanup(self._restore)

    def _restore(self):
        server.CONFIG_FILE = self._old_config_file
        server.SESS_DIR = self._old_sess_dir

    def _init_repo(self):
        subprocess.run(
            ["git", "init", "-q", str(self.project)], check=True
        )
        subprocess.run(
            ["git", "-C", str(self.project), "config", "user.email", "t@example.com"],
            check=True,
        )
        subprocess.run(
            ["git", "-C", str(self.project), "config", "user.name", "Test"],
            check=True,
        )
        (self.project / "tracked.txt").write_text("original\n", encoding="utf-8")
        subprocess.run(["git", "-C", str(self.project), "add", "."], check=True)
        subprocess.run(
            ["git", "-C", str(self.project), "commit", "-q", "-m", "initial"],
            check=True,
        )

    def _save_session(self, session_id="sess-1", cwd=None):
        server.save_session(
            {
                "id": session_id,
                "agent": "claude",
                "cwd": cwd if cwd is not None else str(self.project),
                "turns": [],
            }
        )
        return session_id

    def _get_git_diff(self, session_id):
        handler = _RecordingHandler()
        target = "/project/git-diff?" + urllib.parse.urlencode(
            {"session_id": session_id}
        )
        commands.GET_HANDLERS["/project/git-diff"](
            handler, urllib.parse.urlparse(target), {}
        )
        return handler

    def test_non_repository_folder_returns_the_plain_no_history_message(self):
        """BUILD 57 correction: hermetic for a stranger, and reproduces the
        exact bad-ancestor condition this build fixed without depending on
        this machine's real HOME. A `.git` marker sitting AT HOME itself
        must never be walked up to and accepted as an unrelated child
        folder's project root -- `find_project_root()`'s ancestor walk
        must stop AT home, never past it, and never treat home's own
        marker as a match for something merely beneath it. A disposable
        fake HOME (with its own `.git` marker) placed inside this test's
        owned temp root, with the plain session folder nested beneath it,
        reproduces that exact real-world shape deterministically.
        """
        fake_home = self.root / "fake_home"
        fake_home.mkdir()
        (fake_home / ".git").mkdir()
        plain_folder = fake_home / "plain-folder"
        plain_folder.mkdir()

        old_home_env = os.environ.get("HOME")
        os.environ["HOME"] = str(fake_home)
        try:
            session_id = self._save_session(cwd=str(plain_folder))
            handler = self._get_git_diff(session_id)
        finally:
            if old_home_env is None:
                os.environ.pop("HOME", None)
            else:
                os.environ["HOME"] = old_home_env

        self.assertFalse(handler.payload["ok"])
        self.assertEqual(
            handler.payload["error"], "This folder has no Git history to inspect."
        )
        self.assertEqual(handler.payload["files"], [])
        self.assertEqual(handler.payload["diff"], "")
        # The real root selection kept the session's own folder -- never
        # promoted the fake HOME (whose marker must not count) up to it.
        self.assertEqual(
            os.path.realpath(handler.payload["cwd"]),
            os.path.realpath(str(plain_folder)),
        )

    def test_a_failed_status_produces_ok_false_empty_result_and_fixed_error(
        self,
    ):
        self._init_repo()
        session_id = self._save_session()
        real_run = commands._run_read_only

        def _fake_run(cmd, cwd=None, timeout=12, strip=True):
            if len(cmd) >= 3 and cmd[3] == "status":
                return False, (
                    "fatal: not a git repository (or any of the parent "
                    "directories): .git\nusage: git status [options]"
                )
            return real_run(cmd, cwd=cwd, timeout=timeout, strip=strip)

        with mock.patch.object(commands, "_run_read_only", side_effect=_fake_run):
            handler = self._get_git_diff(session_id)

        self.assertFalse(handler.payload["ok"])
        self.assertEqual(
            handler.payload["error"], "Could not read this folder's Git changes."
        )
        self.assertEqual(handler.payload["files"], [])
        self.assertEqual(handler.payload["diff"], "")
        self.assertNotIn("fatal", handler.payload["error"])
        self.assertNotIn("usage:", handler.payload["error"])
        self.assertNotIn(str(self.root), handler.payload["error"])

    def test_a_failed_diff_comparison_also_produces_ok_false_and_fixed_error(
        self,
    ):
        self._init_repo()
        session_id = self._save_session()
        real_run = commands._run_read_only
        diff_invoked = []

        def _fake_run(cmd, cwd=None, timeout=12, strip=True):
            if len(cmd) >= 3 and cmd[3] == "diff":
                diff_invoked.append(cmd)
                return False, "fatal: bad revision 'HEAD'\nusage: git diff [options]"
            return real_run(cmd, cwd=cwd, timeout=timeout, strip=strip)

        with mock.patch.object(commands, "_run_read_only", side_effect=_fake_run):
            handler = self._get_git_diff(session_id)

        # A repository with a real commit must still reach and invoke the
        # actual `git diff HEAD` comparison -- this build's ordering
        # correction only skips it for a genuinely unborn HEAD.
        self.assertTrue(
            diff_invoked, "a repository with a real commit must invoke git diff HEAD"
        )
        self.assertFalse(handler.payload["ok"])
        self.assertEqual(
            handler.payload["error"], "Could not read this folder's Git changes."
        )
        self.assertEqual(handler.payload["files"], [])
        self.assertEqual(handler.payload["diff"], "")
        self.assertNotIn("fatal", handler.payload["error"])
        self.assertNotIn("usage:", handler.payload["error"])

    def test_a_timed_out_head_probe_on_a_real_commit_stays_the_generic_failure(
        self,
    ):
        # BUILD 46 (typed HEAD probe correction): a real committed
        # repository with a real tracked change, but its `rev-parse
        # --verify -q HEAD` probe times out (an execution failure, not
        # Git's own exit code 1 for "no such commit"). A plain ok/fail
        # boolean here can't tell the two apart, so this used to be
        # misread as a valid unborn repository -- ok:true, no_commits_yet,
        # its real diff suppressed. Only `_run_read_only_returncode`'s
        # exit-code contract for the HEAD probe is forced; `git status`
        # and `git symbolic-ref` (if reached) stay real.
        self._init_repo()
        (self.project / "tracked.txt").write_text("changed\n", encoding="utf-8")
        session_id = self._save_session()
        real_returncode = commands._run_read_only_returncode
        real_run = commands._run_read_only
        diff_invoked = []

        def _fake_returncode(cmd, cwd=None, timeout=12):
            if len(cmd) >= 3 and cmd[3] == "rev-parse":
                return None  # an execution failure: timeout/OSError/missing exe
            return real_returncode(cmd, cwd=cwd, timeout=timeout)

        def _recording_run(cmd, cwd=None, timeout=12, strip=True):
            if len(cmd) >= 3 and cmd[3] == "diff":
                diff_invoked.append(cmd)
            return real_run(cmd, cwd=cwd, timeout=timeout, strip=strip)

        with mock.patch.object(
            commands, "_run_read_only_returncode", side_effect=_fake_returncode
        ), mock.patch.object(commands, "_run_read_only", side_effect=_recording_run):
            handler = self._get_git_diff(session_id)

        self.assertFalse(handler.payload["ok"], handler.payload)
        self.assertFalse(handler.payload.get("no_commits_yet"))
        self.assertEqual(handler.payload["files"], [])
        self.assertEqual(handler.payload["diff"], "")
        self.assertEqual(
            handler.payload["error"], "Could not read this folder's Git changes."
        )
        self.assertNotIn("timed out", handler.payload["error"])
        self.assertNotIn(str(self.root), handler.payload["error"])
        self.assertNotIn("fatal", handler.payload["error"])
        self.assertNotIn("usage:", handler.payload["error"])
        self.assertFalse(
            diff_invoked,
            f"git diff HEAD must never be invoked after a failed HEAD probe: {diff_invoked}",
        )

    def test_the_genuine_unborn_head_probe_exit_code_is_exactly_one(self):
        # Ground truth for the typed-probe correction: confirms the exact
        # Git behavior the fix depends on, independent of any mock.
        subprocess.run(["git", "init", "-q", str(self.project)], check=True)
        returncode = commands._run_read_only_returncode(
            ["git", "-C", str(self.project), "rev-parse", "--verify", "-q", "HEAD"],
            timeout=10,
        )
        self.assertEqual(returncode, 1)

    def test_a_successful_comparison_preserves_actual_hunk_text_status_and_branch(
        self,
    ):
        self._init_repo()
        (self.project / "tracked.txt").write_text("changed\n", encoding="utf-8")
        session_id = self._save_session()

        handler = self._get_git_diff(session_id)

        self.assertTrue(handler.payload["ok"])
        self.assertTrue(handler.payload["branch"])
        self.assertEqual(
            handler.payload["files"], [{"status": "M", "path": "tracked.txt"}]
        )
        self.assertIn("-original", handler.payload["diff"])
        self.assertIn("+changed", handler.payload["diff"])

    def test_an_unborn_repository_with_no_commits_is_a_successful_no_history_state(
        self,
    ):
        # BUILD 46 (corrected ordering): a folder can be a valid Git
        # repository before its first commit. `git status --porcelain`
        # succeeds and reports untracked files there. `HEAD` must be
        # proven not to resolve to a commit BEFORE `git diff HEAD` is ever
        # invoked -- never invoke the comparison first and reinterpret its
        # failure afterward. Records every real `_run_read_only` call (the
        # real Git process still runs each time) to assert the exact
        # subcommand ordering, never a mocked stderr string standing in
        # for the old missing-HEAD failure oracle.
        subprocess.run(["git", "init", "-q", str(self.project)], check=True)
        (self.project / "first.txt").write_text("hello\n", encoding="utf-8")
        session_id = self._save_session()

        real_run = commands._run_read_only
        calls = []

        def _recording_run(cmd, cwd=None, timeout=12, strip=True):
            calls.append(cmd)
            return real_run(cmd, cwd=cwd, timeout=timeout, strip=strip)

        with mock.patch.object(
            commands, "_run_read_only", side_effect=_recording_run
        ):
            handler = self._get_git_diff(session_id)

        self.assertTrue(handler.payload["ok"], handler.payload)
        self.assertTrue(handler.payload.get("no_commits_yet"))
        self.assertEqual(
            handler.payload["files"], [{"status": "??", "path": "first.txt"}]
        )
        subcommands = [cmd[3] for cmd in calls if len(cmd) > 3]
        self.assertNotIn(
            "diff",
            subcommands,
            f"git diff HEAD must never be invoked for an unborn repository: {calls}",
        )
        self.assertEqual(handler.payload["diff"], "")
        self.assertNotIn("fatal", str(handler.payload))
        self.assertNotIn("usage:", str(handler.payload))
        self.assertNotIn(str(self.root), str(handler.payload.get("error", "")))

    def test_valid_successful_diffs_are_never_stripped_as_if_they_were_errors(
        self,
    ):
        # A successful (ok_status AND ok_diff True) comparison must not be
        # affected at all by the new failure-handling branch, even when
        # the diff or status text happens to contain words like "error".
        self._init_repo()
        (self.project / "tracked.txt").write_text(
            "line one\nerror-looking-content\n", encoding="utf-8"
        )
        session_id = self._save_session()

        handler = self._get_git_diff(session_id)

        self.assertTrue(handler.payload["ok"])
        self.assertIn("error-looking-content", handler.payload["diff"])


if __name__ == "__main__":
    unittest.main()
