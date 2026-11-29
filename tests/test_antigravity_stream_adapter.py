"""BUILD 25 — the hidden Antigravity stream adapter.

Google Antigravity CLI (`agy`) uses a different wire format from Gemini:
top-level `event` (not `type`), nested `step_update`/`result` payloads, and
conversation-id-based resume instead of session-id. This adapter is added
under the internal agent key `antigravity` but is NOT exposed in any
picker, `/state`, `/client/models`, or Flutter fallback yet -- BUILD 26
does that only after this adapter is proven here.

Fake process/control objects and real emitted-event replay throughout; no
source-shape assertions.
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


class _FakeStdoutLines:
    def __init__(self, lines, release_after_first=None):
        self._lines = list(lines)
        self._release_after_first = release_after_first

    def __iter__(self):
        for index, line in enumerate(self._lines):
            yield line
            if index == 0 and self._release_after_first is not None:
                self._release_after_first.wait()


class _FakeHangingStdout:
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


def _init_event(conversation_id):
    return json.dumps({"event": "init", "conversation_id": conversation_id})


def _agent_response_event(text_delta):
    return json.dumps(
        {
            "event": "step_update",
            "step_update": {"step_type": "agent_response", "text_delta": text_delta},
        }
    )


def _tool_event(tool_name, output=None, error=None, parameters=None):
    """The OFFICIAL documented tool shape
    (antigravity.google/docs/cli/headless/#tool-calls-in-the-stream):
    details live nested under tool_info, not top-level fields."""
    tool_info = {"name": tool_name}
    if parameters is not None:
        tool_info["parameters"] = parameters
    if output is not None:
        tool_info["output"] = output
    if error is not None:
        tool_info["error"] = error
    step = {
        "step_type": "tool",
        "tool_name": tool_name,
        "tool_info": tool_info,
    }
    return json.dumps({"event": "step_update", "step_update": step})


def _result_event(status="SUCCESS", response="", error="", conversation_id="", usage=None):
    payload = {"status": status, "response": response}
    if error:
        payload["error"] = error
    if conversation_id:
        payload["conversation_id"] = conversation_id
    if usage is not None:
        payload["usage"] = usage
    return json.dumps({"event": "result", "result": payload})


class AntigravityAdapterBase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self._orig_run_process = srv.run_process
        self._orig_debug_log = srv.DEBUG_LOG_FILE
        self._orig_init_timeout = getattr(srv, "ANTIGRAVITY_INIT_TIMEOUT", None)
        srv.DEBUG_LOG_FILE = os.path.join(self._tmp.name, "debug.jsonl")
        self.addCleanup(self._restore)

    def _restore(self):
        srv.run_process = self._orig_run_process
        srv.DEBUG_LOG_FILE = self._orig_debug_log
        if self._orig_init_timeout is not None:
            srv.ANTIGRAVITY_INIT_TIMEOUT = self._orig_init_timeout

    def _install_fake_process(self, process):
        self._captured_command = None

        def _fake_run_process(command, cwd, control):
            self._captured_command = list(command)
            return process

        srv.run_process = _fake_run_process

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


class InternalDefaultsAndBinaryDetection(AntigravityAdapterBase):
    # Whether Antigravity is a SELECTABLE public client is a BUILD 26
    # question, owned by tests/test_antigravity_public_client.py. This
    # class owns only the internal settings/label defaults and agy binary
    # resolution that both builds depend on.
    def test_internal_defaults_and_label_exist(self):
        self.assertEqual(srv.UI_AGENT_LABELS.get("antigravity"), "Antigravity")
        self.assertEqual(
            srv.DEFAULT_AGENT_SETTINGS.get("antigravity"),
            {"model": "Auto", "effort": "Default"},
        )
        self.assertEqual(
            srv.UI_DEFAULT_AGENT_SETTINGS.get("antigravity"),
            {"model": "Auto", "effort": "Default"},
        )

    def test_installed_cli_path_searches_for_agy(self):
        self._orig_which = srv.shutil.which
        try:
            seen = {}

            def _fake_which(name, path=None):
                seen["name"] = name
                return None

            srv.shutil.which = _fake_which
            srv.installed_cli_path("antigravity")
            self.assertEqual(seen.get("name"), "agy")
        finally:
            srv.shutil.which = self._orig_which


class FirstAndResumedCommandsAreExact(AntigravityAdapterBase):
    def test_first_turn_command_has_no_default_flags_and_redacts_the_prompt(self):
        lines = [_init_event("conv-1"), _result_event(response="Hi.")]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        srv.stream_antigravity(self._session(), "the real secret prompt", "", emit, control)

        self.assertEqual(
            self._captured_command,
            ["agy", "-p", "the real secret prompt", "--output-format", "stream-json"],
        )
        command_events = [
            e for e in events if e.get("type") == "work" and e.get("kind") == "command"
        ]
        self.assertTrue(command_events)
        logged = command_events[0]["content"]
        self.assertIn("<prompt>", logged)
        self.assertNotIn("the real secret prompt", logged)

    def test_explicit_model_and_effort_flags_and_conversation_resume(self):
        session = self._session()
        session["backend"]["session_id"] = "conv-existing"
        session["backend"]["effort"] = "high"
        lines = [_result_event(response="Ok.")]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        _events, emit = self._emit_collector()
        control = srv.TurnControl()

        srv.stream_antigravity(session, "hi", "custom-model", emit, control)

        self.assertEqual(
            self._captured_command,
            [
                "agy",
                "-p",
                "hi",
                "--output-format",
                "stream-json",
                "--model",
                "custom-model",
                "--effort",
                "high",
                "--conversation",
                "conv-existing",
            ],
        )


class InitSavesTheRealConversationId(AntigravityAdapterBase):
    def test_init_persists_the_conversation_id(self):
        session = self._session()
        lines = [_init_event("conv-real-42"), _result_event(response="Done.")]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        _events, emit = self._emit_collector()
        control = srv.TurnControl()

        srv.stream_antigravity(session, "hi", "", emit, control)

        self.assertEqual(session["backend"]["session_id"], "conv-real-42")
        self.assertTrue(session.get("native_thread_owned"))


class AnswerDeltasStreamOnceInOrder(AntigravityAdapterBase):
    def test_multiple_deltas_stream_live_in_order_with_no_duplication(self):
        lines = [
            _init_event("conv-2"),
            _agent_response_event("Hello, "),
            _agent_response_event("world."),
            _result_event(response="Hello, world."),
        ]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        final_text, _model = srv.stream_antigravity(
            self._session(), "hi", "", emit, control
        )

        deltas = [e["text"] for e in events if e.get("type") == "delta"]
        self.assertEqual(deltas, ["Hello, ", "world."])
        self.assertEqual(final_text, "Hello, world.")

    def test_a_differing_authoritative_response_corrects_only_the_current_answer(
        self,
    ):
        lines = [
            _init_event("conv-3"),
            _agent_response_event("Draft answer"),
            _result_event(response="Final corrected answer"),
        ]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        final_text, _model = srv.stream_antigravity(
            self._session(), "hi", "", emit, control
        )

        deltas = [e for e in events if e.get("type") == "delta"]
        self.assertEqual(len(deltas), 2)
        self.assertEqual(deltas[0]["text"], "Draft answer")
        self.assertEqual(deltas[1]["text"], "Final corrected answer")
        self.assertTrue(deltas[1].get("replace"))
        self.assertEqual(final_text, "Final corrected answer")


class ToolStepsAreWorkEventsNeverAnswerDeltas(AntigravityAdapterBase):
    def test_tool_steps_never_become_deltas_and_usage_comes_from_result(self):
        lines = [
            _init_event("conv-4"),
            _tool_event(
                "read_file",
                output="contents of file.txt",
                parameters={"path": "file.txt"},
            ),
            _agent_response_event("The file says hello."),
            _result_event(
                response="The file says hello.",
                usage={"input_tokens": 10, "output_tokens": 5},
            ),
        ]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        srv.stream_antigravity(self._session(), "hi", "", emit, control)

        deltas = [e for e in events if e.get("type") == "delta"]
        for delta in deltas:
            self.assertNotIn("contents of file.txt", delta["text"])
        tool_events = [
            e for e in events if e.get("type") == "work" and e.get("kind") == "tool"
        ]
        self.assertTrue(tool_events)
        self.assertIn("read_file", tool_events[0]["content"])
        usage_events = [e for e in events if e.get("type") == "usage"]
        self.assertTrue(usage_events, "no usage event was emitted from the result")

    def test_the_official_documented_tool_output_shape_reaches_the_work_item(self):
        # Exact documented shape: step_update.tool_info.output. Must fail
        # against 4dfd01e, which only read the invented top-level
        # tool_output field and would silently drop this real detail.
        lines = [
            _init_event("conv-tool-output"),
            _tool_event(
                "run_command",
                output="hello\r\n",
                parameters={"CommandLine": "echo hello"},
            ),
            _result_event(response="Ran it."),
        ]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        srv.stream_antigravity(self._session(), "hi", "", emit, control)

        tool_events = [
            e for e in events if e.get("type") == "work" and e.get("kind") == "tool"
        ]
        self.assertTrue(tool_events)
        self.assertIn("run_command", tool_events[0]["content"])
        self.assertIn("hello", tool_events[0]["content"])
        for event in events:
            if event.get("type") == "delta":
                self.assertNotIn("hello", event.get("text", ""))

    def test_the_official_documented_tool_error_object_reaches_the_work_item(self):
        # Exact documented shape: step_update.tool_info.error is an OBJECT
        # with type/message, not a plain string. Must fail against 4dfd01e,
        # which read a nonexistent top-level tool_error string and would
        # silently drop this real failure detail.
        lines = [
            _init_event("conv-tool-error"),
            _tool_event(
                "run_command",
                error={"type": "ExecutionError", "message": "command not found: frobnicate"},
                parameters={"CommandLine": "frobnicate"},
            ),
            _result_event(response="That did not work."),
        ]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        srv.stream_antigravity(self._session(), "hi", "", emit, control)

        tool_events = [
            e for e in events if e.get("type") == "work" and e.get("kind") == "tool"
        ]
        self.assertTrue(tool_events)
        self.assertIn("command not found: frobnicate", tool_events[0]["content"])
        # The whole error object/parameters must never be stringified onto
        # the work surface.
        self.assertNotIn("ExecutionError", tool_events[0]["content"])
        self.assertNotIn("CommandLine", tool_events[0]["content"])
        for event in events:
            if event.get("type") == "delta":
                self.assertNotIn("frobnicate", event.get("text", ""))


class AuthenticationRefusalsMapToTheExactSignInMessage(AntigravityAdapterBase):
    def test_result_authentication_required_maps_to_sign_in_instruction(self):
        lines = [_result_event(status="ERROR", error="authentication required")]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        with self.assertRaises(RuntimeError) as ctx:
            srv.stream_antigravity(self._session(), "hi", "", emit, control)

        self.assertEqual(
            str(ctx.exception),
            "Antigravity needs you to sign in. Open agy in a terminal once, "
            "finish Google sign-in, then try again.",
        )
        for event in events:
            if event.get("type") == "delta":
                self.assertNotIn("authentication", event.get("text", "").lower())

    def test_stderr_authentication_required_maps_to_the_same_message(self):
        self._install_fake_process(
            _FakeProcess(
                _FakeStdoutLines([]),
                returncode=1,
                stderr_text="Error: authentication required. Run agy login.",
            )
        )
        _events, emit = self._emit_collector()
        control = srv.TurnControl()

        with self.assertRaises(RuntimeError) as ctx:
            srv.stream_antigravity(self._session(), "hi", "", emit, control)

        self.assertEqual(
            str(ctx.exception),
            "Antigravity needs you to sign in. Open agy in a terminal once, "
            "finish Google sign-in, then try again.",
        )


class NonAuthFailuresMapToTheGenericMessage(AntigravityAdapterBase):
    def test_a_non_auth_result_failure_maps_to_the_generic_message_and_scrubs_debug(
        self,
    ):
        lines = [
            _result_event(
                status="ERROR",
                error="internal tool crashed at /home/alice/secret/path.txt",
            )
        ]
        self._install_fake_process(_FakeProcess(_FakeStdoutLines(lines)))
        events, emit = self._emit_collector()
        control = srv.TurnControl()

        with self.assertRaises(RuntimeError) as ctx:
            srv.stream_antigravity(self._session(), "hi", "", emit, control)

        self.assertEqual(
            str(ctx.exception),
            "Antigravity could not complete this turn. Details were saved "
            "in the debug log.",
        )
        for event in events:
            if event.get("type") == "delta":
                self.assertNotIn("/home/alice", event.get("text", ""))
        record = self._last_debug_line()
        self.assertEqual(record["event"], "antigravity_result_failure")
        self.assertIn("internal tool crashed", record["detail"])

    def test_a_non_auth_exit_maps_to_the_generic_message(self):
        self._install_fake_process(
            _FakeProcess(
                _FakeStdoutLines([]),
                returncode=1,
                stderr_text="agy: unexpected internal error, traceback follows...",
            )
        )
        _events, emit = self._emit_collector()
        control = srv.TurnControl()

        with self.assertRaises(RuntimeError) as ctx:
            srv.stream_antigravity(self._session(), "hi", "", emit, control)

        message = str(ctx.exception)
        self.assertEqual(
            message,
            "Antigravity could not complete this turn. Details were saved "
            "in the debug log.",
        )
        self.assertNotIn("agy exited", message)
        self.assertNotIn("traceback", message.lower())


class Section19ContractMatchesGemini(AntigravityAdapterBase):
    def test_a_silent_child_is_terminated_and_cleans_state(self):
        srv.ANTIGRAVITY_INIT_TIMEOUT = 0.2
        released = threading.Event()
        process = _FakeProcess(_FakeHangingStdout(released))
        self._install_fake_process(process)
        _events, emit = self._emit_collector()
        control = srv.TurnControl()
        session = self._session()
        result = {}

        def _run():
            try:
                srv.stream_antigravity(session, "hi", "", emit, control)
            except Exception as error:  # noqa: BLE001
                result["error"] = error

        thread = threading.Thread(target=_run)
        thread.start()
        thread.join(timeout=5)
        if thread.is_alive():
            released.set()
            thread.join(timeout=2)
            self.fail(
                "stream_antigravity did not return after the init timeout "
                "-- the first-output watchdog did not fire"
            )

        self.assertIn("error", result)
        message = str(result["error"])
        self.assertIn("did not start", message)
        self.assertIn("Send it again", message)
        self.assertGreaterEqual(process.terminate_calls + process.kill_calls, 1)
        self.assertNotIn("session_id", session["backend"])
        self.assertFalse(session.get("native_thread_owned"))

    def test_one_early_delta_protects_a_slow_but_alive_turn(self):
        srv.ANTIGRAVITY_INIT_TIMEOUT = 0.1
        later = threading.Event()
        lines = _FakeStdoutLines(
            [_init_event("conv-5"), _result_event(response="Done eventually.")],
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
                result["value"] = srv.stream_antigravity(
                    session, "hi", "", emit, control
                )
            except Exception as error:  # noqa: BLE001
                result["error"] = error

        thread = threading.Thread(target=_run)
        thread.start()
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
        self.assertEqual(result["value"], ("Done eventually.", "Auto"))

    def test_a_cancelled_turn_uses_turn_stopped_message(self):
        process = _FakeProcess(_FakeStdoutLines([]))
        self._install_fake_process(process)
        _events, emit = self._emit_collector()
        control = srv.TurnControl()
        control.stop_reason = "user pressed Stop"
        control.cancel.set()

        with self.assertRaises(RuntimeError) as ctx:
            srv.stream_antigravity(self._session(), "hi", "", emit, control)

        message = str(ctx.exception)
        self.assertEqual(message, srv.turn_stopped_message(control))
        self.assertNotIn("did not start", message)


class DispatchRoutesOnlyAntigravityToThisAdapter(AntigravityAdapterBase):
    def test_pick_backend_routes_antigravity_and_still_routes_gemini(self):
        self.assertEqual(
            srv.pick_backend({"agent": "antigravity", "backend": {}}), "antigravity"
        )
        self.assertEqual(srv.pick_backend({"agent": "gemini", "backend": {}}), "gemini")

    def test_run_turn_dispatches_antigravity_to_the_new_adapter(self):
        called = {}

        def _fake_stream_antigravity(session, user_text, model, emit, control):
            called["hit"] = True
            return "ok", "Auto"

        orig = srv.stream_antigravity
        srv.stream_antigravity = _fake_stream_antigravity
        try:
            session = {"agent": "antigravity", "backend": {}}
            result = srv.run_turn(session, "hi", "", lambda event: None, srv.TurnControl())
            self.assertTrue(called.get("hit"))
            self.assertEqual(result, ("ok", "Auto"))
        finally:
            srv.stream_antigravity = orig


if __name__ == "__main__":
    unittest.main()
