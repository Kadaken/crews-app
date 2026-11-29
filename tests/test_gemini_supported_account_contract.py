"""BUILD 24 — the retained Gemini path must be honest and bounded.

Gemini CLI retired personal-Google-account access
(https://github.com/google-gemini/gemini-cli/discussions/28017); API-key and
enterprise Code Assist accounts still work. Three real defects followed from
treating Gemini as either fully supported or fully retired:

1. The visible label ("Gemini CLI") invited a personal-account user into a
   path that no longer works for them.
2. `stream_gemini()` could emit a raw account-refusal string as a normal
   delta before checking whether the turn failed, from either the result
   event or nonzero stderr -- the refusal flashed on screen unclassified.
3. A `gemini` child that never wrote a single stdout byte (a hung MCP/auth
   handshake, or a silent retired-account refusal) blocked the turn queue
   forever; nothing else about a Gemini turn is time-limited.

This module proves the fix with a fake process/control, not source-shape
assertions.
"""
import json
import os
import sys
import tempfile
import threading
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402

APPROVED_MESSAGE = (
    "Gemini CLI no longer supports personal Google accounts. Use Antigravity "
    "CLI, or configure Gemini CLI with a Gemini API key or enterprise Code "
    "Assist account."
)


class _FakeStdoutLines:
    """A finite, already-materialized set of stdout lines -- normal
    completion, immediate EOF, or one line followed by a real delay."""

    def __init__(self, lines, release_after_first=None):
        self._lines = list(lines)
        self._release_after_first = release_after_first

    def __iter__(self):
        for index, line in enumerate(self._lines):
            yield line
            if index == 0 and self._release_after_first is not None:
                self._release_after_first.wait()


class _FakeHangingStdout:
    """A child that is alive but has written zero bytes. Blocks until the
    test explicitly releases it (the watchdog's terminate()/kill() call, or
    the test's own emergency release if the watchdog never fires)."""

    def __init__(self, released_event):
        self._released = released_event

    def __iter__(self):
        self._released.wait()
        return
        yield  # pragma: no cover - makes this a generator function


class _FakeProcess:
    def __init__(self, stdout, returncode=0, stderr_text=""):
        self.stdout = stdout
        self.returncode = returncode
        # process_stderr_text() reads these two attributes directly -- no
        # real drain thread needed, since _stderr_drain is left unset.
        self._stderr_chunks = [stderr_text] if stderr_text else []
        self._alive = True
        self.terminate_calls = 0
        self.kill_calls = 0

    def poll(self):
        return None if self._alive else self.returncode

    def terminate(self):
        self.terminate_calls += 1
        self._alive = False
        release = getattr(self.stdout, "_released", None)
        if release is not None:
            release.set()

    def kill(self):
        self.kill_calls += 1
        self._alive = False
        release = getattr(self.stdout, "_released", None)
        if release is not None:
            release.set()

    def wait(self):
        return self.returncode


_MISSING = object()


class GeminiSupportedAccountContractBase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self._orig_run_process = srv.run_process
        self._orig_debug_log = srv.DEBUG_LOG_FILE
        # getattr, not direct access: at a pre-fix commit this constant does
        # not exist yet, and that absence is itself one of the things a
        # temporary old-code run needs to survive rather than error on in
        # shared setUp -- each test must reach its OWN intended failure.
        self._orig_init_timeout = getattr(srv, "GEMINI_INIT_TIMEOUT", _MISSING)
        srv.DEBUG_LOG_FILE = os.path.join(self._tmp.name, "debug.jsonl")
        self.addCleanup(self._restore)

    def _restore(self):
        srv.run_process = self._orig_run_process
        srv.DEBUG_LOG_FILE = self._orig_debug_log
        if self._orig_init_timeout is _MISSING:
            if hasattr(srv, "GEMINI_INIT_TIMEOUT"):
                delattr(srv, "GEMINI_INIT_TIMEOUT")
        else:
            srv.GEMINI_INIT_TIMEOUT = self._orig_init_timeout

    def _install_fake_process(self, process):
        srv.run_process = lambda command, cwd, control: process

    def _session(self):
        return {"backend": {}, "cwd": self._tmp.name}

    def _emit_collector(self):
        events = []
        return events, events.append

    def _last_debug_line(self):
        with open(srv.DEBUG_LOG_FILE, encoding="utf-8") as handle:
            lines = [line for line in handle.read().splitlines() if line.strip()]
        self.assertTrue(lines, "no debug event was written")
        return json.loads(lines[-1])


class BothServerPayloadsUseTheApprovedLabel(GeminiSupportedAccountContractBase):
    def test_ui_agent_options_payload_uses_the_exact_label(self):
        payload = srv.ui_agent_options_payload({})
        by_key = {entry["key"]: entry for entry in payload}
        self.assertEqual(
            by_key["gemini"]["label"], "Gemini CLI — API key / Enterprise"
        )

    def test_build_model_discovery_agents_uses_the_exact_label(self):
        agents = srv.build_model_discovery_agents()
        by_key = {entry["key"]: entry for entry in agents}
        self.assertEqual(
            by_key["gemini"]["label"], "Gemini CLI — API key / Enterprise"
        )


class AResultRefusalNeverFlashesRawFirst(GeminiSupportedAccountContractBase):
    def test_result_failure_raises_the_friendly_message_with_no_raw_delta(self):
        refusal = (
            "Your personal account is no longer supported for Gemini CLI "
            "access."
        )
        lines = [
            json.dumps({"type": "init", "session_id": "sess-1"}),
            json.dumps({"type": "result", "result": refusal, "status": "error"}),
        ]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        with self.assertRaises(RuntimeError) as ctx:
            srv.stream_gemini(self._session(), "hi", "", emit, control)

        self.assertEqual(str(ctx.exception), APPROVED_MESSAGE)
        for event in events:
            if event.get("type") == "delta":
                self.assertNotIn("personal account", event.get("text", ""))
        record = self._last_debug_line()
        self.assertEqual(record["event"], "gemini_result_failure")
        self.assertIn("personal account", record["detail"])


class TheSameRefusalOnStderrProducesTheSamePublicExplanation(
    GeminiSupportedAccountContractBase
):
    def test_stderr_only_refusal_produces_the_same_message(self):
        refusal = (
            "Error: individual account access has stopped for Gemini CLI."
        )
        self._install_fake_process(
            _FakeProcess(
                _FakeStdoutLines([]),
                returncode=1,
                stderr_text=refusal,
            )
        )
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        with self.assertRaises(RuntimeError) as ctx:
            srv.stream_gemini(self._session(), "hi", "", emit, control)

        message = str(ctx.exception)
        self.assertEqual(message, APPROVED_MESSAGE)
        self.assertNotIn("Gemini exited", message)
        self.assertNotIn(refusal, message)


class ARefusalCarriedOnlyInTheErrorFieldIsStillClassified(
    GeminiSupportedAccountContractBase
):
    def test_error_field_only_refusal_gets_the_approved_explanation(self):
        # Google's own official retirement wording lands in the result
        # event's "error" field with "result" empty/absent -- reading only
        # event.get("result") (as 13a2291 did) classifies an empty string
        # and falls through to the generic "Gemini turn failed."
        official_wording = (
            "Gemini CLI has stopped serving requests for individual "
            "accounts."
        )
        lines = [
            json.dumps({"type": "init", "session_id": "sess-3"}),
            json.dumps(
                {
                    "type": "result",
                    "error": official_wording,
                    "status": "error",
                }
            ),
        ]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        with self.assertRaises(RuntimeError) as ctx:
            srv.stream_gemini(self._session(), "hi", "", emit, control)

        self.assertEqual(str(ctx.exception), APPROVED_MESSAGE)
        for event in events:
            if event.get("type") == "delta":
                self.assertNotIn("individual", event.get("text", ""))


class OrdinaryErrorsAreNotMisclassified(GeminiSupportedAccountContractBase):
    def test_model_unavailable_is_not_treated_as_account_retirement(self):
        self.assertEqual(
            srv.classify_gemini_account_refusal("Gemini model unavailable"), ""
        )


class ANeverStartedChildIsEndedAndCleaned(GeminiSupportedAccountContractBase):
    def test_a_silent_child_is_terminated_at_the_short_timeout_and_cleans_state(
        self,
    ):
        srv.GEMINI_INIT_TIMEOUT = 0.2
        released = threading.Event()
        process = _FakeProcess(_FakeHangingStdout(released))
        self._install_fake_process(process)
        _events, emit = self._emit_collector()
        control = srv.TurnControl()
        session = self._session()

        result = {}

        def _run():
            try:
                srv.stream_gemini(session, "hi", "", emit, control)
            except Exception as error:  # noqa: BLE001
                result["error"] = error

        thread = threading.Thread(target=_run)
        thread.start()
        # Emergency release: if the watchdog never fires (e.g. against a
        # pre-fix build with no GEMINI_INIT_TIMEOUT/watchdog at all), this
        # test must FAIL rather than hang the suite forever.
        thread.join(timeout=5)
        if thread.is_alive():
            released.set()
            thread.join(timeout=2)
            self.fail(
                "stream_gemini did not return after the init timeout -- "
                "the first-output watchdog did not fire"
            )

        self.assertIn("error", result, "stream_gemini did not raise at all")
        message = str(result["error"])
        self.assertIn("did not start", message)
        self.assertIn("Send it again", message)
        self.assertGreaterEqual(process.terminate_calls + process.kill_calls, 1)
        self.assertNotIn("session_id", session["backend"])
        self.assertFalse(session.get("native_thread_owned"))


class AChildThatProducesOutputIsNeverTerminated(GeminiSupportedAccountContractBase):
    def test_one_early_line_protects_a_slow_but_alive_turn(self):
        srv.GEMINI_INIT_TIMEOUT = 0.1
        later = threading.Event()
        lines = _FakeStdoutLines(
            [
                json.dumps({"type": "init", "session_id": "sess-2"}),
                json.dumps(
                    {"type": "result", "result": "All done.", "status": "success"}
                ),
            ],
            release_after_first=later,
        )
        process = _FakeProcess(lines)
        self._install_fake_process(process)
        _events, emit = self._emit_collector()
        control = srv.TurnControl()
        session = self._session()
        result = {}

        def _run():
            try:
                result["value"] = srv.stream_gemini(session, "hi", "", emit, control)
            except Exception as error:  # noqa: BLE001
                result["error"] = error

        thread = threading.Thread(target=_run)
        thread.start()
        # Well past GEMINI_INIT_TIMEOUT -- proves the watchdog does not fire
        # once real output has arrived, however long completion then takes.
        thread.join(timeout=1)
        self.assertTrue(thread.is_alive(), "test setup issue: turn ended too early")
        self.assertEqual(process.terminate_calls, 0)
        self.assertEqual(process.kill_calls, 0)

        later.set()
        thread.join(timeout=5)
        self.assertFalse(thread.is_alive())
        self.assertEqual(process.terminate_calls, 0)
        self.assertEqual(process.kill_calls, 0)
        self.assertNotIn("error", result)
        self.assertEqual(result["value"], ("All done.", "Auto"))


class StopAndCancelStayCorrectlyLabelled(GeminiSupportedAccountContractBase):
    def test_a_cancelled_turn_uses_turn_stopped_message_not_the_startup_message(
        self,
    ):
        process = _FakeProcess(_FakeStdoutLines([]))
        self._install_fake_process(process)
        _events, emit = self._emit_collector()
        control = srv.TurnControl()
        control.stop_reason = "user pressed Stop"
        control.cancel.set()

        with self.assertRaises(RuntimeError) as ctx:
            srv.stream_gemini(self._session(), "hi", "", emit, control)

        message = str(ctx.exception)
        self.assertEqual(message, srv.turn_stopped_message(control))
        self.assertNotIn("did not start", message)


if __name__ == "__main__":
    unittest.main()
