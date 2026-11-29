"""Work that outlives its turn shows up in the app.

Reported 2026-09-03 with a screenshot: the reply said "beta+26 is still
compiling ... about 9 more minutes, then I publish", the turn said Done, and
the window showed nothing at all. The build was on another machine, so Crews
could not have detected it — the agent had to say so, and had no way to.

The endpoints and the Workers pane already existed. What was missing: a word
the agent could type, the wiring that tells it which chat it is in, and a
place on the chat screen where the answer shows up between turns.
"""
import json
import os
import subprocess
import tempfile
import sys
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402

JOB_CLI = os.path.join(ROOT, "tools", "bin", "crews-job")


class TheAgentCanSayIt(unittest.TestCase):
    def test_the_command_ships_and_runs(self):
        self.assertTrue(os.access(JOB_CLI, os.X_OK), "crews-job must be runnable")
        done = subprocess.run(
            [JOB_CLI, "--help"], capture_output=True, text=True, timeout=30
        )
        self.assertEqual(done.returncode, 0)
        for word in ("start", "done", "failed", "list"):
            self.assertIn(word, done.stdout)

    def test_outside_a_chat_it_says_so_rather_than_failing_silently(self):
        env = dict(os.environ)
        env.pop("CREWS_SESSION_ID", None)
        done = subprocess.run(
            [JOB_CLI, "start", "x"],
            capture_output=True,
            text=True,
            timeout=30,
            env=env,
        )
        self.assertEqual(done.returncode, 1)
        self.assertIn("CREWS_SESSION_ID", done.stderr)

    def test_an_agent_process_is_told_which_chat_it_is_in(self):
        env = srv.subprocess_env("chat-123")
        self.assertEqual(env["CREWS_SESSION_ID"], "chat-123")
        self.assertTrue(env["CREWS_BRIDGE_TOKEN"])
        self.assertIn("127.0.0.1", env["CREWS_BRIDGE_URL"])

    def test_the_command_is_on_that_process_path(self):
        env = srv.subprocess_env("chat-123")
        self.assertIn(srv.AGENT_BIN_DIR, env["PATH"].split(os.pathsep))
        self.assertEqual(
            os.path.realpath(os.path.join(srv.AGENT_BIN_DIR, "crews-job")),
            os.path.realpath(JOB_CLI),
        )

    def test_a_process_with_no_chat_behind_it_is_told_nothing(self):
        env = srv.subprocess_env()
        self.assertNotIn("CREWS_SESSION_ID", env)

    def test_the_shipped_rules_tell_the_agent_to_use_it(self):
        # A route nothing documents is a route that never gets used: that is
        # exactly why the endpoints sat unreachable.
        manual = os.path.expanduser("~/agent-docs/Crews.md")
        if not os.path.isfile(manual):
            self.skipTest("owner manual not present on this machine")
        with open(manual, encoding="utf-8") as handle:
            text = handle.read()
        self.assertIn("crews-job start", text)
        self.assertIn("crews-job done", text)
        # And told to use the two things that stop him having to ask.
        self.assertIn("Always pass `--produces`", text)
        self.assertIn("Wait for the machine before you start", text)


class TheAppCanShowIt(unittest.TestCase):
    def test_running_jobs_ride_the_poll_the_app_already_makes(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('"background_jobs": running_background_jobs(),', source)

    def test_the_rows_carry_what_the_app_needs_and_nothing_else(self):
        jobs = srv.running_background_jobs()
        self.assertIsInstance(jobs, list)
        for job in jobs:
            self.assertEqual(
                sorted(job),
                [
                    "can_rerun",
                    "command",
                    "created_at",
                    "ended",
                    "ended_at",
                    "expected_seconds",
                    "has_log",
                    "id",
                    "note",
                    "produces",
                    "source_session_id",
                    "title",
                    "verified",
                ],
            )

    def test_the_bar_claims_elapsed_time_and_never_progress(self):
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        self.assertIn("class _BackgroundJobsBar", app)
        self.assertIn("still running", app)
        # No bar, no percentage, no estimate: progress is not measurable here.
        start = app.index("class _BackgroundJobsBar")
        block = app[start : start + 4000]
        for forbidden in ("LinearProgressIndicator", "CircularProgressIndicator"):
            self.assertNotIn(forbidden, block)

    def test_the_bar_draws_nothing_when_there_is_nothing(self):
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        start = app.index("class _BackgroundJobsBarState")
        block = app[start : start + 3000]
        self.assertIn("if (widget.jobs.isEmpty) return const SizedBox.shrink();", block)
        # And no clock ticking behind an empty row for the life of the app.
        self.assertIn("_tick?.cancel()", block)


class ItShipsWithTheRelease(unittest.TestCase):
    def test_the_installer_copies_it(self):
        with open(os.path.join(ROOT, "install-native.sh"), encoding="utf-8") as handle:
            text = handle.read()
        self.assertIn('cp "$root/tools/bin/crews-job"', text)
        self.assertIn('chmod 755 "$tool_dir/bin/crews-job"', text)

    def test_the_release_refuses_to_pass_without_it(self):
        with open(
            os.path.join(ROOT, "tools", "verify_release.sh"), encoding="utf-8"
        ) as handle:
            text = handle.read()
        self.assertIn('bridge/tools/bin/crews-job', text)

class CrewsSeesItWithoutBeingTold(unittest.TestCase):
    """The agent forgetting to say so must not leave him blind.

    Taken from a real turn (2026-09-03 14:48): the agent ran
    `setsid nohup /home/example-user/bin/build-windows > /tmp/... 2>&1 &`, wrote "about
    13 minutes, then published", and the turn went Done with nothing on screen.
    Reported: "we still don't have an indicator of any work being done... I
    need eyes on things that are happening."

    That command came through the Bash tool. Crews read it and threw the fact
    away.
    """

    REAL = (
        'cd "/home/example-user/Projects/Open Projects/codeop" && findmnt -n -o TARGET '
        "/dev/nvme1n1p1 >/dev/null 2>&1 || sudo mount /dev/nvme1n1p1 /run/media"
        "/example-user/Storage 2>&1 | head -1; virsh domstate build-vm 2>&1 | head -1; "
        "setsid nohup /home/example-user/bin/build-windows > /tmp/codeop-win-b27.log 2>&1 &"
    )

    def test_the_reported_command_is_recognised(self):
        self.assertTrue(srv.DETACHED_COMMAND_PATTERN.search(self.REAL))
        self.assertEqual(
            srv.detached_command_signature(self.REAL),
            "/home/example-user/bin/build-windows",
        )

    def test_the_wrappers_are_not_mistaken_for_the_program(self):
        # A row reading "setsid" tells him nothing.
        for command in (
            "nohup ./build.sh &",
            "setsid nohup ./build.sh > /tmp/x.log 2>&1 &",
            "sudo nohup /usr/bin/make -j8 &",
        ):
            self.assertNotIn(
                srv.detached_command_signature(command),
                ("setsid", "nohup", "sudo", ""),
                command,
            )

    def test_an_ordinary_command_opens_nothing(self):
        for command in (
            "ls -la",
            "make -j8",
            "cd /x && npm run build 2>&1 | tail -3",
            "python3 run.py",
            "grep -r foo . 2>&1",
        ):
            self.assertFalse(
                srv.DETACHED_COMMAND_PATTERN.search(command), command
            )
            self.assertEqual(srv.detached_command_signature(command), "", command)

    def test_it_is_wired_into_the_tool_the_command_arrives_on(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("note_detached_command(workbench_id, shell_command)", source)

    def test_a_row_is_only_for_work_that_outlives_its_turn(self):
        # `run_in_background` work does NOT: the client tracks that shell and
        # brings the model back when it finishes. Opening a row for one put
        # four "cd /home/example-user/... still running" lines on screen for a
        # six-second `flutter test`, and none of them could ever close --
        # a backgrounded shell has no process of its own to watch.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertNotIn('tool_input.get("run_in_background")', source)
        self.assertIn("A row that can never close is", source)

    def test_an_ordinary_command_never_opens_one(self):
        for command in (
            'cd "/x" && flutter test 2>&1 | tail -80',
            "cd /x && echo hi && python3 y.py",
            "grep -rn foo . 2>&1 | head",
        ):
            opened = bool(
                srv.DETACHED_COMMAND_PATTERN.search(command)
            ) and bool(srv.detached_command_signature(command))
            self.assertFalse(opened, command)

    def test_a_row_has_to_earn_its_place(self):
        # Three junk rows appeared -- `rm`, `disown`, `cd /tmp/...` -- all of
        # them lines that merely CONTAINED a detaching word or ended in `&`,
        # and all of them finished before the row was drawn. Asked: "are those
        # 3 working windows builds... correctly there?" They were not.
        #
        # A hand-kept list of "trivial" commands would be another list, and
        # this codebase has been bitten by one already. The test is whether
        # the work is actually there.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("def _open_detached_row_if_real(", source)
        self.assertIn("if _detached_command_running(program):", source)
        self.assertIn("if log_path and os.path.exists(log_path):", source)
        self.assertIn("detached_row_skipped", source)

    def test_it_waits_before_deciding_nothing_is_there(self):
        # A shell just forked is not in the process table yet, and a log file
        # appears a beat after the redirect.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("tries=6, gap=0.5", source)

    def test_a_real_detached_build_still_opens_one(self):
        command = (
            'cd "/x" && setsid nohup /home/example-user/bin/build-windows '
            "> /tmp/a.log 2>&1 &"
        )
        self.assertTrue(srv.DETACHED_COMMAND_PATTERN.search(command))
        self.assertTrue(srv.detached_command_signature(command))

    def test_still_running_is_asked_by_NAME_not_by_command_line(self):
        # `pgrep -f` on a path matches any shell that merely MENTIONS it --
        # including the agent's own -- so it reported a build still running
        # when the build had never started. Measured while building this.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('["pgrep", "-x", name]', source)
        self.assertNotIn('["pgrep", "-f", program]', source)

    def test_the_name_is_truncated_the_way_the_kernel_truncates_it(self):
        # TASK_COMM_LEN: anything longer matches nothing at all.
        self.assertEqual(
            srv.detached_process_name("/opt/a-very-long-program-name-here"),
            "a-very-long-pro",
        )

    def test_giving_up_is_said_on_the_row_not_only_in_a_log(self):
        # Eight of these fired on 2026-09-03 and the rows kept reading "still
        # running" the whole time. Giving up is right; going quiet about it is
        # the silence the feature exists to end.
        #
        # 2026-09-08: this branch DID update the note and the row still read
        # "still running" anyway, because only the note changed -- the status
        # a real job of this exact shape sat stuck on "running" for the next
        # twelve hours. See test_detached_watch_never_dies_silently.py for
        # the behavioral proof; this is the source-shape half of that fix.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        start = source.index('"detached_never_appeared"')
        block = source[start : start + 600]
        self.assertIn("never seen running", block)
        self.assertIn("_orphan(", block)
        orphan_start = source.index("def _orphan(")
        orphan_block = source[orphan_start : orphan_start + 1300]
        self.assertIn("update_background_worker_job(", orphan_block)
        self.assertIn('status="interrupted"', orphan_block)

    def test_a_program_that_never_appears_is_left_alone(self):
        # A wrapper that execs something else, or work that really runs on
        # another machine. Guessing it finished would be worse than the row
        # staying up for `crews-job done` to close.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("appear_timeout", source)
        self.assertIn("detached_never_appeared", source)


class AnEndingIsReported(unittest.TestCase):
    """A row that vanishes reads as "finished".

    The real one (2026-09-03): the build VM was shut off, the log stopped on
    "== building ==", and for twenty minutes nothing said so while the agent
    claimed thirteen more minutes and then published. Reported: "that's
    actually fully Crews's fault. I was not given critical information."

    So the job ENDS instead of disappearing, carrying how long it really ran
    and the last line its own log wrote. Neither is a guess. Nothing claims it
    succeeded, because nothing can know that.
    """

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="crews-log-")

    def test_the_log_path_comes_from_the_command_itself(self):
        self.assertEqual(
            srv.detached_log_path(
                "setsid nohup /home/example-user/bin/build-windows "
                "> /tmp/codeop-win-b27.log 2>&1 &"
            ),
            "/tmp/codeop-win-b27.log",
        )

    def test_a_command_that_throws_its_output_away_has_no_log(self):
        self.assertEqual(
            srv.detached_log_path("nohup ./x.sh > /dev/null 2>&1 &"), ""
        )
        self.assertEqual(srv.detached_log_path("nohup ./x.sh &"), "")

    def test_the_last_line_is_what_the_work_actually_said(self):
        path = os.path.join(self.dir, "build.log")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write("== sending this commit ==\n== building ==\n\n")
        self.assertEqual(srv.detached_last_log_line(path), "== building ==")

    def test_a_missing_log_says_nothing_rather_than_inventing(self):
        self.assertEqual(
            srv.detached_last_log_line(os.path.join(self.dir, "gone.log")), ""
        )

    def test_how_long_it_ran_reads_as_plain_time(self):
        self.assertEqual(srv.human_duration(9), "9s")
        self.assertEqual(srv.human_duration(75), "1m 15s")
        self.assertEqual(srv.human_duration(3700), "1h 1m")

    def test_an_ended_row_stays_until_it_is_dismissed(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('if not running and job.get("ended_seen"):', source)
        self.assertIn("def mark_background_job_seen(", source)

    def test_a_running_job_cannot_be_dismissed(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('raise RuntimeError("that job is still running")', source)

    def test_the_app_marks_it_stopped_rather_than_removing_it(self):
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        self.assertIn("'ENDED'", app)
        self.assertIn("markBackgroundJobSeen", app)


class ABarOnlyWhenItsOwnHistorySaysSo(unittest.TestCase):
    """Asked for directly: "when I download something from the internet I get a
    load bar... why can't we just make something that seems like we can see
    when it's going to finish?"

    A download has one because the server sends the total size up front. A
    build sends nothing, so the only honest total is the job's OWN past runs --
    three of them, the same rule every other bar in this app follows.
    """

    def test_two_runs_of_the_same_job_share_a_history(self):
        self.assertEqual(
            srv.detached_history_key("/home/example-user/bin/build-windows"),
            "build-windows",
        )

    def test_the_whole_shell_line_is_not_the_key(self):
        # `setsid nohup /home/example-user/bin/...` shapes down to "setsid nohup",
        # which would pool every detached job on the machine into one history.
        self.assertNotEqual(
            srv.command_shape(
                "setsid nohup /home/example-user/bin/build-windows > /tmp/x.log 2>&1 &"
            ),
            srv.detached_history_key("/home/example-user/bin/build-windows"),
        )

    def test_a_first_run_gets_no_bar(self):
        self.assertEqual(
            srv.detached_expected_seconds("/opt/never-run-before-xyz"), 0.0
        )

    def test_the_bar_is_never_drawn_past_the_end(self):
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        self.assertIn("(ran / job.expectedSeconds).clamp(0.0, 1.0)", app)
        self.assertIn("longer than usual", app)

    def test_no_expectation_means_no_bar_in_the_app_either(self):
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        self.assertIn("if (!job.ended && job.expectedSeconds > 0)", app)


class ARestartCannotStrandARow(unittest.TestCase):
    """The watcher is a thread in the bridge, so a restart used to leave a row
    reading "still running" for ever with nothing looking at it. Found by
    reading the code, before it was reported."""

    def test_the_watch_is_picked_back_up_on_start(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("def resume_detached_watchers(", source)
        self.assertIn("resumed = resume_detached_watchers()", source)

    def test_a_job_whose_program_is_gone_is_ended_not_left_running(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('"ended while the workbench was not running"', source)

    def test_a_resumed_job_keeps_its_real_duration(self):
        # Its start time is on disk; restarting the clock at zero would report
        # a thirteen minute build as a thirty second one.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("resumed = seconds_since_iso(started_at_iso)", source)
        self.assertEqual(srv.seconds_since_iso(""), 0.0)
        self.assertEqual(srv.seconds_since_iso("not a date"), 0.0)

    def test_a_hand_declared_job_is_left_to_its_owner(self):
        # crews-job jobs have no program to watch; only whoever started them
        # knows when they are done.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn(
            "continue  # Declared by hand with crews-job; only its owner ends it.",
            source,
        )


class SilenceIsReported(unittest.TestCase):
    """Watching the process was not enough.

    Three builds died the same way: the VM went down, the log froze on
    "== building ==", and the chat said twelve to fourteen more minutes. The
    local wrapper is not the work -- it can be alive while the VM is off. What
    IS the work is its output, and Crews has the log path from the command.

    This reports SILENCE, which is a fact. It does not say the job is dead;
    that is his call.
    """

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="crews-quiet-")
        self.log = os.path.join(self.dir, "build.log")
        with open(self.log, "w", encoding="utf-8") as handle:
            handle.write("== building ==\n")

    def test_a_growing_log_resets_the_clock(self):
        quiet = {"since": 1.0, "stamp": None, "said": 5.0}
        srv._note_quiet_log("s", "j", self.log, quiet)
        self.assertEqual(quiet["said"], 0.0)
        self.assertIsNotNone(quiet["stamp"])

    def test_a_missing_log_reports_nothing(self):
        quiet = {"since": 0.0, "stamp": None, "said": 0.0}
        srv._note_quiet_log("s", "j", "", quiet)
        self.assertEqual(quiet["since"], 0.0)

    def test_the_stamp_is_size_and_time_not_just_time(self):
        # A log rewritten in place within the same second still changed.
        stamp = srv._log_stamp(self.log)
        self.assertEqual(len(stamp), 2)
        with open(self.log, "a", encoding="utf-8") as handle:
            handle.write("more\n")
        self.assertNotEqual(srv._log_stamp(self.log), stamp)

    def test_silence_is_reported_as_a_fact_not_a_verdict(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("running, but its log has said nothing for", source)
        # No claim about what it means.
        self.assertNotIn("the build has died", source)

    def test_it_is_not_said_more_than_once_a_minute(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('if quiet["said"] and now - quiet["said"] < 60:', source)


class WaitingIsFreeAndItIsTheAppDoingIt(unittest.TestCase):
    """Three Windows builds died in one afternoon, each launched while the last
    VM was still shutting down. `virsh domstate win11-build` said `shut off`
    the whole time and nothing looked.

    Holding until a condition is true costs no tokens: a shell command runs
    every few seconds until it succeeds. The model is not asked anything.
    """

    def test_the_command_offers_a_wait(self):
        done = subprocess.run(
            [JOB_CLI, "wait", "--help"], capture_output=True, text=True, timeout=30
        )
        self.assertEqual(done.returncode, 0)
        for word in ("--why", "--timeout", "--every"):
            self.assertIn(word, done.stdout)

    def test_a_condition_that_holds_returns_go(self):
        env = dict(os.environ)
        env["CREWS_SESSION_ID"] = "no-such-session"
        env["CREWS_BRIDGE_URL"] = "http://127.0.0.1:9"  # nothing listening
        done = subprocess.run(
            [JOB_CLI, "wait", "true", "--timeout", "5"],
            capture_output=True,
            text=True,
            timeout=30,
            env=env,
        )
        # No bridge to draw a row on; the WAIT itself still has to work.
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("ok after", done.stdout)

    def test_a_condition_that_never_holds_refuses_to_go(self):
        env = dict(os.environ)
        env["CREWS_SESSION_ID"] = "no-such-session"
        env["CREWS_BRIDGE_URL"] = "http://127.0.0.1:9"
        done = subprocess.run(
            [JOB_CLI, "wait", "false", "--timeout", "3", "--every", "1"],
            capture_output=True,
            text=True,
            timeout=40,
            env=env,
        )
        self.assertEqual(done.returncode, 1)
        self.assertIn("nothing was started", done.stderr)

    def test_the_shipped_rules_tell_the_agent_to_wait(self):
        manual = os.path.expanduser("~/agent-docs/Crews.md")
        if not os.path.isfile(manual):
            self.skipTest("owner manual not present on this machine")
        with open(manual, encoding="utf-8") as handle:
            text = handle.read()
        self.assertIn("crews-job wait", text)
        self.assertIn("must NOT start", text)


class VerifiedIsChecked(unittest.TestCase):
    """"It just leaves me hanging, doesn't publish on its own."

    A job can now say what it will produce, and when it stops Crews looks. That
    check is free: the file is there, it is not empty, and it was written after
    the work started. Only a checked answer gets a colour -- a job that
    declared nothing still reads ENDED in grey, because a detached process
    leaves no exit code and "complete" would be inventing it.
    """

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="crews-verify-")

    def test_the_thing_it_made_is_proof(self):
        path = os.path.join(self.dir, "build.zip")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write("x" * 500)
        verdict, detail = srv.verify_detached_product(path, time.time() - 30)
        self.assertEqual(verdict, "yes")
        self.assertIn("500", detail)

    def test_a_missing_thing_is_not_verified(self):
        verdict, detail = srv.verify_detached_product(
            os.path.join(self.dir, "gone.zip"), time.time() - 30
        )
        self.assertEqual(verdict, "no")
        self.assertIn("not there", detail)

    def test_an_empty_file_is_not_proof(self):
        path = os.path.join(self.dir, "empty.zip")
        open(path, "w").close()
        self.assertEqual(
            srv.verify_detached_product(path, time.time() - 30)[0], "no"
        )

    def test_last_run_s_artifact_is_not_proof_of_this_run(self):
        # Reporting the OLD zip as proof would be the exact lie this exists to
        # stop -- it is how "published" was said about a build that died.
        path = os.path.join(self.dir, "stale.zip")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write("x")
        verdict, detail = srv.verify_detached_product(path, time.time() + 600)
        self.assertEqual(verdict, "no")
        self.assertIn("older than this run", detail)

    def test_declaring_nothing_claims_nothing(self):
        self.assertEqual(srv.verify_detached_product("", time.time()), ("", ""))

    def test_the_agent_can_declare_it(self):
        done = subprocess.run(
            [JOB_CLI, "start", "--help"], capture_output=True, text=True, timeout=30
        )
        self.assertIn("--produces", done.stdout)

    def test_a_verdict_is_the_only_thing_that_earns_a_colour(self):
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        self.assertIn("'yes' => 'VERIFIED'", app)
        self.assertIn("'no' => 'NOT VERIFIED'", app)
        self.assertIn("_ => 'ENDED'", app)

    def test_run_again_refuses_while_the_same_work_is_running(self):
        # Five build-windows rows appeared because every click started another
        # one: "it kept asking me if i wanted to restart the windows thing and
        # i kept saying yes." Asking is not a guard when the answer is always
        # yes -- the app has to be the one that says no.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        start = source.index("def rerun_background_job(")
        block = source[start : start + 1800]
        self.assertIn("_running_job_for_program(source_id, program)", block)
        self.assertIn("is already running", block)

    def test_a_second_start_of_the_same_work_is_called_out(self):
        # It no longer draws a SECOND row -- five stacked rows was the
        # complaint -- it says it on the one already there.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("started again while the first was still going", source)
        self.assertIn("two at once is how three of these died", source)

    def test_one_tool_call_opens_one_row(self):
        # A streaming assistant message arrives many times over, and this ran
        # again for every tool call already in it.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("if use_id and use_id in _handled_tool_uses:", source)
        self.assertIn("_handled_tool_uses.add(use_id)", source)

    def test_run_again_runs_the_same_command_and_asks_first(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("def rerun_background_job(", source)
        self.assertIn('raise RuntimeError("that job is still running")', source)
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        self.assertIn("Run it again?", app)


class TheOutputIsTheWorkNotTheProcess(unittest.TestCase):
    """`build-windows` starts an ssh on the build machine and EXITS in seconds.

    Watching its name said "still running" for a wrapper that had been gone
    nine minutes -- and would have said "never seen running" about a build that
    was very much alive. Asked: "I'm not sure why this run again came up...did
    something end abruptly? or is this a mistake?"

    A log that is still growing is a job that is still going, whatever is or is
    not in the process table.
    """

    def test_a_growing_log_counts_as_alive(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        start = source.index("def _watch_detached_command(")
        block = source[start : source.index("def human_duration(", start)]
        self.assertIn("fresh = _log_stamp(log_path)", block)
        self.assertIn("if fresh is not None and fresh != stamp:", block)
        self.assertIn("seen = True", block)

    def test_it_ends_only_once_the_output_stops_too(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn(
            "if stamp is None or time.monotonic() - last_change > DETACHED_QUIET_SECONDS:",
            source,
        )

    def test_no_log_still_ends_the_moment_the_process_goes(self):
        # A job that keeps no log has nothing else to go on, and waiting three
        # minutes for silence that can never break would be worse.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("if stamp is None or", source)

    def test_giving_up_needs_BOTH_no_process_and_no_output(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("and it wrote no ", source)


class ManyJobsAreOneButton(unittest.TestCase):
    """Five rows stacked over the viewer, and none of them saying what the
    work was.

    "Instead of dropping a list, how about we turn it into a button. And it
    shouldn't ONLY ever say windows. It should say whatever it's doing... This
    keeps the clutter off the screen."
    """

    def test_the_row_is_named_after_the_work_not_the_interpreter(self):
        # `bash scripts/package_flutter_release.sh` is not "bash".
        self.assertEqual(
            os.path.basename(
                srv.detached_command_signature(
                    'cd "/x" && setsid nohup bash scripts/package_flutter_release.sh '
                    "> /tmp/a.log 2>&1 &"
                )
            ),
            "package_flutter_release.sh",
        )
        self.assertEqual(
            os.path.basename(
                srv.detached_command_signature(
                    "nohup python3 server/codeop_server.py > /tmp/c.log 2>&1 &"
                )
            ),
            "codeop_server.py",
        )

    def test_the_same_job_twice_updates_one_row_rather_than_adding_another(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("ONE ROW PER JOB", source)
        self.assertIn("started again while the first was still going", source)
        self.assertIn("return clean_text(clash.get(\"id\"))", source)

    def test_more_than_one_collapses_into_a_button(self):
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        self.assertIn("final collapsed = widget.jobs.length > 1 && !_expanded;", app)
        self.assertIn("'${widget.jobs.length} jobs'", app)

    def test_the_button_says_what_the_work_is(self):
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        start = app.index("String _summary() {")
        block = app[start : start + 900]
        self.assertIn("job.title", block)
        self.assertIn("and ${names.length - 1} more", block)

    def test_one_job_is_still_just_a_line(self):
        app = open(
            os.path.join(ROOT, "app", "lib", "main.dart"), encoding="utf-8"
        ).read()
        self.assertIn("if (widget.jobs.length > 1)", app)


class AWaitingLoopSaysHowLongItCanTake(unittest.TestCase):
    """`for i in $(seq 1 180); do ... sleep 20; done` is up to an HOUR inside
    one command, and Crews sees nothing until it returns.

    That is what "continuously working without ever coming to an end" actually
    was: not a loop of model calls, not fanned-out agents -- one shell command
    politely waiting for a CI run.

    The ceiling is arithmetic: iterations times the sleep. No guessing.
    """

    REAL = (
        'cd "/x" && for i in $(seq 1 180); do S=$(gh run view 1 --json status); '
        'case "$S" in completed*) break;; esac; sleep 20; done'
    )

    def test_the_reported_loop_reads_sixty_minutes(self):
        self.assertEqual(srv.waiting_loop_seconds(self.REAL), 3600.0)

    def test_brace_loops_count_too(self):
        self.assertEqual(
            srv.waiting_loop_seconds("for i in {1..30}; do sleep 2; done"), 60.0
        )

    def test_work_is_not_waiting(self):
        for command in (
            "make -j8",
            "sleep 5",
            "for i in $(seq 1 100); do echo x; done",
            'cd /x && flutter test 2>&1 | tail -80',
        ):
            self.assertEqual(srv.waiting_loop_seconds(command), 0.0, command)

    def test_it_reaches_the_bar_the_app_already_draws(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('tool_event["expected_seconds"] = round(waiting, 1)', source)
        self.assertIn('tool_event["waiting"] = True', source)


class AWaitSaysWhatItIsWaitingOn(unittest.TestCase):
    """"I feel like we shouldn't need it to time out to find out. YOU would
    never do that, so why would it happen in crews?"

    Fair. A poll loop already runs its own check every few seconds. Crews runs
    the same check and says what it says, so an hour of waiting is not an hour
    of blank screen. Nothing is asked of the model, and nothing new runs on the
    machine: it is the agent's own probe at the agent's own cadence.
    """

    LOOP = (
        'cd "/x" && for i in $(seq 1 180); do '
        "S=$(gh run view 33933902456 --json status,conclusion "
        "-q '.status+\" \"+(.conclusion//\"\")' 2>/dev/null); "
        'case "$S" in completed*) echo FIN; break;; esac; sleep 20; done'
    )

    def test_the_probe_is_the_query_not_the_branch(self):
        # The loop prints NOTHING while it waits -- it only echoes once done.
        # The query inside the substitution is the part with an answer.
        probe = srv.waiting_loop_probe(self.LOOP)
        self.assertTrue(probe.startswith("gh run view 33933902456"), probe)
        self.assertNotIn("case ", probe)

    def test_the_substitution_is_matched_on_parens_not_greed(self):
        # A lazy regex stops inside the jq filter and returns an unclosed quote.
        self.assertEqual(
            srv._first_substitution('x=$(a -q ".b+(.c//\"\")" ) rest'),
            'a -q ".b+(.c//\"\")"',
        )

    def test_a_loop_that_would_change_something_is_never_run(self):
        for body in (
            "for i in {1..5}; do rm -rf /tmp/x; sleep 1; done",
            "for i in {1..5}; do git push; sleep 1; done",
            "for i in {1..5}; do sudo dnf install x; sleep 1; done",
        ):
            self.assertEqual(srv.waiting_loop_probe(body), "", body)

    def test_a_command_that_is_not_waiting_has_no_probe(self):
        self.assertEqual(srv.waiting_loop_probe("make -j8"), "")
        self.assertEqual(srv.waiting_loop_probe("sleep 5"), "")

    def test_it_only_speaks_when_the_answer_CHANGES(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("if line and line != said:", source)
        self.assertIn("still waiting - ", source)

    def test_it_stops_when_the_turn_does(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("while still_running():", source)
        self.assertIn('lambda: not _watch["turn_done"]', source)



if __name__ == "__main__":
    unittest.main()