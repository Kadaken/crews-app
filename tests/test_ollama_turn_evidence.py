"""BUILD 40 -- truthful Ollama file-work outcomes, one corrective
continuation, and lossless file payloads.

The real installed qwen3-coder:30b-agent executed one read through Crews,
then claimed an update and verification while the requested output file
did not exist and the original stayed unchanged. This module proves the
fix through the real /send admission-to-finalization path, with scripted
fake Ollama chat responses and real temporary project files -- never by
calling the claim detector directly as a callback.
"""
import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import crews_server as server  # noqa: E402


class OllamaTurnEvidenceTests(unittest.TestCase):
    """Exercises the real stream_local_tool_agent()/`/send` finalization
    path with scripted fake Ollama /api/chat responses and real files."""

    SESSION_ID = "ollama-evidence-session"

    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        root = Path(self._tempdir.name)
        self.sessions = root / "sessions"
        self.sessions.mkdir()
        self.cwd = root / "proj"
        self.cwd.mkdir()
        self._old_sess_dir = server.SESS_DIR
        self._old_config = server.CONFIG_FILE
        server.SESS_DIR = str(self.sessions)
        server.CONFIG_FILE = str(root / "config.json")
        self._session_path = self.sessions / f"{self.SESSION_ID}.json"
        self._write_session()
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)

        self._old_ollama_models = server.ollama_models
        self._old_ollama_model_context = server.ollama_model_context
        server.ollama_models = lambda: ["qwen3-coder:30b"]
        server.ollama_model_context = lambda model: 32768

        self._old_urlopen = server.urllib.request.urlopen
        self._responses = []
        self.request_count = 0
        server.urllib.request.urlopen = self._fake_urlopen

    def tearDown(self):
        server.urllib.request.urlopen = self._old_urlopen
        server.ollama_models = self._old_ollama_models
        server.ollama_model_context = self._old_ollama_model_context
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)
        server.SESS_DIR = self._old_sess_dir
        server.CONFIG_FILE = self._old_config
        self._tempdir.cleanup()

    def _write_session(self):
        payload = {
            "id": self.SESSION_ID,
            "agent": "ollama",
            "backend": {"model": "qwen3-coder:30b"},
            "cwd": str(self.cwd),
            "turns": [],
        }
        self._session_path.write_text(json.dumps(payload), encoding="utf-8")

    def _queue(self, *messages):
        self._responses = [
            {"message": message, "prompt_eval_count": 10, "eval_count": 5}
            for message in messages
        ]

    def _fake_urlopen(self, request, timeout=None):
        self.request_count += 1
        if not self._responses:
            raise AssertionError("no more scripted Ollama responses")
        payload = self._responses.pop(0)
        return io.BytesIO(json.dumps(payload).encode("utf-8"))

    def _post_send(self, message="go"):
        handler = object.__new__(server.Handler)
        raw = json.dumps(
            {"session_id": self.SESSION_ID, "message": message}
        ).encode("utf-8")
        handler.path = "/send"
        handler.headers = {"Content-Length": str(len(raw))}
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()
        handler.send_response = lambda *a, **k: None
        handler.send_header = lambda *a, **k: None
        handler.end_headers = lambda *a, **k: None
        handler._deny_foreign_origin = lambda: False
        handler._deny_unauthorized = lambda parsed: False
        handler._cors = lambda: None
        handler._json = lambda status, payload: None
        handler.do_POST()
        return handler.wfile.getvalue().decode("utf-8")

    def _disk_turns(self):
        return json.loads(self._session_path.read_text(encoding="utf-8")).get(
            "turns"
        ) or []

    # (a) -----------------------------------------------------------------
    def test_a_read_only_false_completion_warns_and_finishes_unverified(self):
        self._queue(
            {"content": "I updated source.txt.", "tool_calls": []},
            {"content": "I did not change anything after all.", "tool_calls": []},
        )
        output = self._post_send("please update source.txt")

        self.assertIn(
            "Unverified: the reply described file changes that executed "
            "tools did not confirm.",
            output,
        )
        self.assertIn("Files changed: 0.", output)
        turns = self._disk_turns()
        self.assertEqual(len(turns), 1)
        self.assertEqual(turns[-1]["status"], "unverified")

    # (b) -----------------------------------------------------------------
    def test_b_exactly_two_requests_when_both_candidates_falsely_claim_success(
        self,
    ):
        self._queue(
            {"content": "I updated source.txt.", "tool_calls": []},
            {"content": "Created value-proof.txt.", "tool_calls": []},
        )
        output = self._post_send("please update files")

        self.assertEqual(self.request_count, 2)
        self.assertIn("Unverified", output)
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "unverified")

    # (c) -----------------------------------------------------------------
    def test_c_permitted_corrective_write_uses_the_real_writer_and_appears_in_evidence(
        self,
    ):
        self._queue(
            {"content": "Created value-proof.txt.", "tool_calls": []},
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "write_file",
                            "arguments": {
                                "path": "value-proof.txt",
                                "content": "new value",
                            },
                        }
                    }
                ],
            },
            {"content": "Done.", "tool_calls": []},
        )
        output = self._post_send("please create value-proof.txt")

        self.assertIn("Files changed: value-proof.txt.", output)
        self.assertEqual(
            (self.cwd / "value-proof.txt").read_text(encoding="utf-8"),
            "new value",
        )

    # (d) -----------------------------------------------------------------
    def test_d_a_denied_corrective_write_cannot_count_as_a_change(self):
        self._queue(
            {"content": "Created escape.txt.", "tool_calls": []},
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "write_file",
                            "arguments": {
                                "path": "../escape.txt",
                                "content": "x",
                            },
                        }
                    }
                ],
            },
            {"content": "Done.", "tool_calls": []},
        )
        output = self._post_send("do it")

        self.assertIn("Files changed: 0.", output)
        self.assertFalse((self.cwd.parent / "escape.txt").exists())

    # (e) -----------------------------------------------------------------
    def test_e_a_successful_change_to_another_file_cannot_support_a_named_claim(
        self,
    ):
        self._queue(
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "write_file",
                            "arguments": {"path": "other.txt", "content": "hi"},
                        }
                    }
                ],
            },
            {"content": "I updated source.txt.", "tool_calls": []},
            {"content": "I did not change source.txt after all.", "tool_calls": []},
        )
        output = self._post_send("do it")

        self.assertEqual(self.request_count, 3)
        self.assertIn("Unverified", output)
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "unverified")

    # (f) -----------------------------------------------------------------
    def test_f_ordinary_read_only_explanation_does_not_prompt(self):
        self._queue(
            {
                "content": "The value in source.txt looks correct already.",
                "tool_calls": [],
            }
        )
        output = self._post_send("check things")

        self.assertNotIn("Unverified", output)
        self.assertEqual(self.request_count, 1)
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "completed")

    # (g) -----------------------------------------------------------------
    def test_g_successful_change_filenames_deduplicate(self):
        (self.cwd / "dup.txt").write_text("v1", encoding="utf-8")
        self._queue(
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "write_file",
                            "arguments": {"path": "dup.txt", "content": "v2"},
                        }
                    }
                ],
            },
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "edit_file",
                            "arguments": {
                                "path": "dup.txt",
                                "old_text": "v2",
                                "new_text": "v3",
                            },
                        }
                    }
                ],
            },
            {"content": "Updated dup.txt.", "tool_calls": []},
        )
        output = self._post_send("do it")

        self.assertIn("Files changed: dup.txt.", output)
        self.assertNotIn("dup.txt, dup.txt", output)

    # (h) -----------------------------------------------------------------
    def test_h_state_does_not_leak_to_a_subsequent_turn(self):
        self._queue(
            {"content": "I updated source.txt.", "tool_calls": []},
            {"content": "I did not change anything.", "tool_calls": []},
        )
        self._post_send("first")

        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)
        self._queue(
            {"content": "I updated source.txt again.", "tool_calls": []},
            {"content": "I did not change anything this time either.", "tool_calls": []},
        )
        output_two = self._post_send("second")

        # A fresh TurnControl per turn, and the detector/evidence state
        # being purely local to this call, means the SECOND turn's own
        # unsupported claim must still be caught -- if state from the
        # first turn had leaked (e.g. `corrected_once` staying True, or
        # the evidence list carrying over), this claim would slip through
        # uncaught.
        self.assertIn("Unverified", output_two)
        turns = self._disk_turns()
        self.assertEqual(len(turns), 2)
        self.assertEqual(turns[0]["status"], "unverified")
        self.assertEqual(turns[1]["status"], "unverified")

    # (i) -----------------------------------------------------------------
    def test_i_cancellation_preserves_evidence_and_its_original_status(self):
        self._queue(
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "write_file",
                            "arguments": {"path": "keep.txt", "content": "v2"},
                        }
                    }
                ],
            },
            {"content": "should never be reached", "tool_calls": []},
        )
        real_local_tool_result = server.local_tool_result

        def _cancel_after_first_tool(name, arguments, cwd, emit, control):
            result = real_local_tool_result(name, arguments, cwd, emit, control)
            control.cancel.set()
            return result

        server.local_tool_result = _cancel_after_first_tool
        try:
            output = self._post_send("do it")
        finally:
            server.local_tool_result = real_local_tool_result

        self.assertIn("Files changed: keep.txt.", output)
        self.assertEqual((self.cwd / "keep.txt").read_text(encoding="utf-8"), "v2")
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "cancelled")

    # START 56 correction ---------------------------------------------------
    def test_j_a_connection_failure_on_the_first_request_has_error_status_live_evidence_and_persisted_evidence(
        self,
    ):
        def _failed_urlopen(request, timeout=None):
            raise ConnectionError("test connection failed")

        server.urllib.request.urlopen = _failed_urlopen
        output = self._post_send("do it")

        self.assertIn('"type": "error"', output)
        self.assertIn("Files changed: 0.", output)
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "error")
        agent_texts = [
            item.get("text", "")
            for item in turns[-1]["items"]
            if item.get("type") == "agentMessage"
        ]
        self.assertTrue(
            any("Files changed: 0." in text for text in agent_texts),
            agent_texts,
        )

    def test_k_a_failed_inference_after_a_successful_real_tool_write_ends_with_that_filename(
        self,
    ):
        self._queue(
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "write_file",
                            "arguments": {"path": "kept.txt", "content": "v1"},
                        }
                    }
                ],
            },
        )
        real_urlopen = self._fake_urlopen

        def _fail_second_request(request, timeout=None):
            if self.request_count >= 1:
                raise ConnectionError("test connection failed on step 2")
            return real_urlopen(request, timeout=timeout)

        server.urllib.request.urlopen = _fail_second_request
        output = self._post_send("do it")

        self.assertIn("Files changed: kept.txt.", output)
        self.assertEqual((self.cwd / "kept.txt").read_text(encoding="utf-8"), "v1")
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "error")

    def test_l_the_exact_warning_is_in_the_persisted_agentmessage_and_the_streamed_final_delta(
        self,
    ):
        self._queue(
            {"content": "I updated source.txt.", "tool_calls": []},
            {"content": "I did not change anything.", "tool_calls": []},
        )
        output = self._post_send("do it")

        self.assertIn(
            '"type": "delta", "text": "I did not change anything.\\n\\n'
            "Unverified: the reply described file changes that executed "
            'tools did not confirm.\\n\\nFiles changed: 0."',
            output,
        )
        turns = self._disk_turns()
        agent_texts = [
            item.get("text", "")
            for item in turns[-1]["items"]
            if item.get("type") == "agentMessage"
        ]
        self.assertTrue(
            any(
                "Unverified: the reply described file changes" in text
                for text in agent_texts
            ),
            agent_texts,
        )

    def test_m_directory_qualified_and_inline_backticked_mismatches_trigger_one_correction_after_an_unrelated_success(
        self,
    ):
        self._queue(
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "write_file",
                            "arguments": {
                                "path": "a/proof.txt",
                                "content": "v1",
                            },
                        }
                    }
                ],
            },
            {"content": "I updated `b/proof.txt`.", "tool_calls": []},
            {"content": "I did not change b/proof.txt after all.", "tool_calls": []},
        )
        (self.cwd / "a").mkdir()

        output = self._post_send("do it")

        self.assertEqual(self.request_count, 3)
        self.assertIn("Unverified", output)
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "unverified")

    def test_n_warning_and_evidence_survive_a_cancellation_that_happens_after_detection(
        self,
    ):
        self._queue(
            {"content": "I updated source.txt.", "tool_calls": []},
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "write_file",
                            "arguments": {"path": "source.txt", "content": "v2"},
                        }
                    }
                ],
            },
            {"content": "should never be reached", "tool_calls": []},
        )
        real_local_tool_result = server.local_tool_result

        def _cancel_after_tool(name, arguments, cwd, emit, control):
            result = real_local_tool_result(name, arguments, cwd, emit, control)
            control.cancel.set()
            return result

        server.local_tool_result = _cancel_after_tool
        try:
            output = self._post_send("do it")
        finally:
            server.local_tool_result = real_local_tool_result

        self.assertIn("Unverified", output)
        self.assertIn("Files changed: source.txt.", output)
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "cancelled")
        agent_texts = [
            item.get("text", "")
            for item in turns[-1]["items"]
            if item.get("type") == "agentMessage"
        ]
        combined = "\n".join(agent_texts)
        self.assertEqual(combined.count("Files changed:"), 1)

    def test_o_evidence_is_never_duplicated_on_a_normal_exit(self):
        self._queue({"content": "All good.", "tool_calls": []})
        output = self._post_send("do it")

        self.assertEqual(output.count("Files changed:"), 1)

    def test_p_a_bare_unique_filename_matches_its_one_changed_path(self):
        self.assertIsNone(
            server.ollama_unsupported_completion_claim(
                "I updated proof.txt.", ["a/proof.txt"]
            )
        )

    def test_q_a_dot_slash_qualified_claim_matches_the_exact_changed_path(self):
        self.assertIsNone(
            server.ollama_unsupported_completion_claim(
                "I updated ./proof.txt.", ["proof.txt"]
            )
        )

    # START 57 correction ---------------------------------------------------
    def test_r_a_successful_read_followed_by_a_read_only_verification_claim_finishes_completed_with_no_warning(
        self,
    ):
        # RED against b022dd6: "verified" was in the mutation-verb
        # vocabulary, but successful evidence only ever comes from
        # write/edit events -- a truthful read-only verification looked
        # exactly like an unsupported change and wrongly triggered a
        # third request and an unverified turn.
        (self.cwd / "source.txt").write_text("colour: blue", encoding="utf-8")
        self._queue(
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "read_file",
                            "arguments": {"path": "source.txt"},
                        }
                    }
                ],
            },
            {
                "content": (
                    "I verified source.txt contains the expected colour value."
                ),
                "tool_calls": [],
            },
        )
        output = self._post_send("check the colour")

        self.assertEqual(self.request_count, 2)
        self.assertNotIn("Unverified", output)
        self.assertIn("Files changed: 0.", output)
        self.assertEqual(
            (self.cwd / "source.txt").read_text(encoding="utf-8"), "colour: blue"
        )
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "completed")

    def test_s_a_mixed_update_and_verify_claim_without_a_real_write_still_triggers_one_correction(
        self,
    ):
        # The paired case: "verified" no longer trips the detector on its
        # own, but "updated" still does -- a claim combining both, backed
        # by no successful write/edit, must still be caught.
        (self.cwd / "source.txt").write_text("colour: blue", encoding="utf-8")
        self._queue(
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "read_file",
                            "arguments": {"path": "source.txt"},
                        }
                    }
                ],
            },
            {
                "content": "I updated source.txt and verified the colour value.",
                "tool_calls": [],
            },
            {"content": "I did not actually change source.txt.", "tool_calls": []},
        )
        output = self._post_send("check and fix the colour")

        self.assertEqual(self.request_count, 3)
        self.assertIn("Unverified", output)
        self.assertIn("Files changed: 0.", output)
        turns = self._disk_turns()
        self.assertEqual(turns[-1]["status"], "unverified")

    def test_t_a_subsequent_ordinary_read_verify_turn_has_no_sticky_state(self):
        (self.cwd / "source.txt").write_text("colour: blue", encoding="utf-8")
        self._queue(
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "read_file",
                            "arguments": {"path": "source.txt"},
                        }
                    }
                ],
            },
            {
                "content": "I updated source.txt and verified the colour value.",
                "tool_calls": [],
            },
            {"content": "I did not actually change source.txt.", "tool_calls": []},
        )
        self._post_send("first")

        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)
        self._queue(
            {
                "content": "",
                "tool_calls": [
                    {
                        "function": {
                            "name": "read_file",
                            "arguments": {"path": "source.txt"},
                        }
                    }
                ],
            },
            {
                "content": (
                    "I verified source.txt contains the expected colour value."
                ),
                "tool_calls": [],
            },
        )
        output_two = self._post_send("second")

        self.assertNotIn("Unverified", output_two)
        turns = self._disk_turns()
        self.assertEqual(len(turns), 2)
        self.assertEqual(turns[0]["status"], "unverified")
        self.assertEqual(turns[1]["status"], "completed")


class OllamaUnverifiedWorkerReconciliationTests(unittest.TestCase):
    """(j): `unverified` is a terminal turn status for worker job
    reconciliation, same as completed/error/cancelled/interrupted --
    a stale job left `running` over an `unverified` durable session is
    repaired, not restarted, by the next identical spawn."""

    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        root = Path(self._tempdir.name)
        self.sessions = root / "sessions"
        self.sessions.mkdir()
        self.cwd = root / "proj"
        self.cwd.mkdir()
        self._old_sess_dir = server.SESS_DIR
        self._old_config = server.CONFIG_FILE
        self._old_worker_jobs_path = server.WORKER_JOBS_PATH
        server.SESS_DIR = str(self.sessions)
        server.CONFIG_FILE = str(root / "config.json")
        server.WORKER_JOBS_PATH = str(root / "worker-jobs.json")
        self.source_id = "ollama-evidence-worker-source"
        server.save_session(
            {
                "id": self.source_id,
                "agent": "claude",
                "cwd": str(self.cwd),
                "turns": [],
            }
        )

    def tearDown(self):
        server.SESS_DIR = self._old_sess_dir
        server.CONFIG_FILE = self._old_config
        server.WORKER_JOBS_PATH = self._old_worker_jobs_path
        self._tempdir.cleanup()

    def test_an_unverified_terminal_turn_is_recognized_and_repairs_a_stale_job(
        self,
    ):
        worker, start_needed = server.spawn_worker_session_with_status(
            self.source_id, "build the proof", agent="claude", model="", effort=""
        )
        self.assertTrue(start_needed)
        session = server.load_session(worker["id"])
        session["turns"][-1]["status"] = "unverified"
        server.save_session(session)
        server.mark_worker_job_status(worker["id"], "running")

        reconciled, reconciled_start_needed = server.spawn_worker_session_with_status(
            self.source_id, "build the proof", agent="claude", model="", effort=""
        )

        self.assertEqual(reconciled["id"], worker["id"])
        self.assertFalse(reconciled_start_needed)
        jobs = server.load_worker_jobs()
        matches = [job for job in jobs if job.get("session_id") == worker["id"]]
        self.assertEqual(len(matches), 1)
        self.assertEqual(matches[0].get("status"), "completed")


class QwenAndNativeToolArgumentByteExactTests(unittest.TestCase):
    """BUILD 40: content/old_text/new_text mean exactly the characters
    between the Qwen dialect's parameter tags. Sends parsed arguments
    through the REAL write_file/edit_file tools and compares disk bytes,
    never asserting on the parsed dict alone."""

    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        self.root = Path(self._tempdir.name)

    def tearDown(self):
        self._tempdir.cleanup()

    @staticmethod
    def _events():
        events = []
        return events, events.append

    def test_qwen_dialect_write_file_content_preserves_a_final_lf(self):
        target = self.root / "final-lf.txt"
        raw = (
            "<function=write_file><parameter=path>final-lf.txt</parameter>"
            "<parameter=content>line one\nline two\n</parameter></function>"
        )
        calls, _visible = server.extract_local_text_tool_calls(raw, {"write_file"})
        arguments = calls[0]["function"]["arguments"]
        _events_list, emit = self._events()
        result = server.local_tool_result(
            "write_file", arguments, str(self.root), emit, server.TurnControl()
        )
        self.assertTrue(result.startswith("OK:"))
        self.assertEqual(target.read_bytes(), b"line one\nline two\n")

    def test_qwen_dialect_write_file_content_preserves_crlf(self):
        target = self.root / "crlf.txt"
        raw = (
            "<function=write_file><parameter=path>crlf.txt</parameter>"
            "<parameter=content>line one\r\nline two\r\n</parameter></function>"
        )
        calls, _visible = server.extract_local_text_tool_calls(raw, {"write_file"})
        arguments = calls[0]["function"]["arguments"]
        _events_list, emit = self._events()
        server.local_tool_result(
            "write_file", arguments, str(self.root), emit, server.TurnControl()
        )
        self.assertEqual(target.read_bytes(), b"line one\r\nline two\r\n")

    def test_qwen_dialect_write_file_content_preserves_leading_and_trailing_spaces(
        self,
    ):
        target = self.root / "spaces.txt"
        raw = (
            "<function=write_file><parameter=path>spaces.txt</parameter>"
            "<parameter=content>   padded content   </parameter></function>"
        )
        calls, _visible = server.extract_local_text_tool_calls(raw, {"write_file"})
        arguments = calls[0]["function"]["arguments"]
        _events_list, emit = self._events()
        server.local_tool_result(
            "write_file", arguments, str(self.root), emit, server.TurnControl()
        )
        self.assertEqual(target.read_bytes(), b"   padded content   ")

    def test_qwen_dialect_edit_file_old_and_new_text_preserve_significant_whitespace(
        self,
    ):
        target = self.root / "edit-ws.txt"
        target.write_text("before\n   anchor text   \nafter\n", encoding="utf-8")
        raw = (
            "<function=edit_file><parameter=path>edit-ws.txt</parameter>"
            "<parameter=old_text>   anchor text   \n</parameter>"
            "<parameter=new_text>   replaced text   \n</parameter></function>"
        )
        calls, _visible = server.extract_local_text_tool_calls(raw, {"edit_file"})
        arguments = calls[0]["function"]["arguments"]
        _events_list, emit = self._events()
        result = server.local_tool_result(
            "edit_file", arguments, str(self.root), emit, server.TurnControl()
        )
        self.assertTrue(result.startswith("OK:"))
        self.assertEqual(
            target.read_bytes(), b"before\n   replaced text   \nafter\n"
        )

    def test_native_json_tool_arguments_already_pass_through_unchanged(self):
        # Native JSON tool_calls never touch extract_local_text_tool_calls's
        # parameter regex at all -- this proves that property still holds
        # by round-tripping coerce_local_tool_calls directly with
        # byte-sensitive content.
        target = self.root / "native.txt"
        raw_calls = [
            {
                "function": {
                    "name": "write_file",
                    "arguments": {
                        "path": "native.txt",
                        "content": "  native content\r\n",
                    },
                }
            }
        ]
        calls = server.coerce_local_tool_calls(raw_calls, {"write_file"})
        arguments = calls[0]["function"]["arguments"]
        if isinstance(arguments, str):
            arguments = json.loads(arguments)
        _events_list, emit = self._events()
        server.local_tool_result(
            "write_file", arguments, str(self.root), emit, server.TurnControl()
        )
        self.assertEqual(target.read_bytes(), b"  native content\r\n")


class OllamaUnsupportedCompletionClaimDetectorTests(unittest.TestCase):
    """Separately tested, conservative claim detector -- pure and
    filesystem-free, per the brief's explicit examples."""

    def test_generic_claims_with_no_successful_change_trigger(self):
        self.assertIsNotNone(
            server.ollama_unsupported_completion_claim("I updated source.txt.", [])
        )
        self.assertIsNotNone(
            server.ollama_unsupported_completion_claim("Created value-proof.txt.", [])
        )
        self.assertIsNotNone(
            server.ollama_unsupported_completion_claim(
                "Complete: Updated the colour value and verified value-proof.txt.",
                [],
            )
        )

    def test_a_claim_naming_a_changed_file_is_supported(self):
        self.assertIsNone(
            server.ollama_unsupported_completion_claim(
                "I updated source.txt.", ["source.txt"]
            )
        )

    def test_future_intentions_never_trigger(self):
        self.assertIsNone(
            server.ollama_unsupported_completion_claim(
                "I will update source.txt next.", []
            )
        )

    def test_questions_never_trigger(self):
        self.assertIsNone(
            server.ollama_unsupported_completion_claim(
                "Should I update source.txt?", []
            )
        )

    def test_negations_never_trigger(self):
        self.assertIsNone(
            server.ollama_unsupported_completion_claim(
                "I did not change anything.", []
            )
        )

    def test_quoted_or_code_instructions_never_trigger(self):
        self.assertIsNone(
            server.ollama_unsupported_completion_claim(
                "Here is an example: `I updated source.txt.`", []
            )
        )
        self.assertIsNone(
            server.ollama_unsupported_completion_claim(
                "```\nI updated source.txt.\n```", []
            )
        )


if __name__ == "__main__":
    unittest.main()
