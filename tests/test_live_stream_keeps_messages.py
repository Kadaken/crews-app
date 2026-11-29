"""The live pane adds each message instead of replacing the last one.

Two halves had the same wrong rule: only the last message of a turn counts.
The saved transcript was fixed first, and the report came back unchanged --
"messages are still disappearing" -- because the LIVE stream still told the
pane to wipe itself whenever a new message started.

This replays the emitted events the way the app does: `replace` means "this is
now the whole pane", anything else is appended.
"""
import json
import os
import sys
import unittest
import unittest.mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def replay(events):
    """What the Conversation pane ends up showing."""
    pane = ""
    for event in events:
        if event.get("type") != "delta":
            continue
        if event.get("replace"):
            pane = event.get("text", "")
        else:
            pane += event.get("text", "")
    return pane


class LiveStream(unittest.TestCase):
    """Drives the same emit logic the turn reader uses."""

    def setUp(self):
        self.events = []
        self.stream = {"buf": "", "shown": "", "start": 0,
                       "fresh": True, "any": False}

    def emit(self, event):
        self.events.append(event)

    def say(self, piece):
        s = self.stream
        if s["fresh"]:
            separator = "\n\n" if s["shown"] else ""
            self.emit({"type": "delta", "text": separator + piece})
            s["start"] = len(s["shown"]) + len(separator)
            s["shown"] += separator + piece
            s["buf"] = piece
            s["fresh"] = False
        else:
            self.emit({"type": "delta", "text": piece})
            s["buf"] += piece
            s["shown"] += piece
        s["any"] = True

    def new_message(self):
        self.stream["fresh"] = True

    def finish(self, final_text):
        s = self.stream
        if not s["any"] or s["buf"].strip() != final_text.strip():
            corrected = s["shown"][: s["start"]] + final_text
            self.emit({"type": "delta", "text": corrected, "replace": True})
            s["shown"] = corrected

    def test_a_question_asked_before_more_work_stays_on_screen(self):
        # The exact reported shape.
        self.say("You: Push the website fix live now?")
        self.new_message()
        self.say("Both agents are back.")
        self.finish("Both agents are back.")
        pane = replay(self.events)
        self.assertIn("You: Push the website fix live now?", pane)
        self.assertIn("Both agents are back.", pane)

    def test_messages_are_separated_and_in_order(self):
        self.say("first")
        self.new_message()
        self.say("second")
        self.new_message()
        self.say("third")
        self.finish("third")
        self.assertEqual(replay(self.events), "first\n\nsecond\n\nthird")

    def test_correcting_the_last_message_keeps_the_earlier_ones(self):
        # The final text is authoritative and may differ from what streamed.
        # Correcting it must not take the earlier messages with it.
        self.say("kept")
        self.new_message()
        self.say("partial str")
        self.finish("partial streamed text, corrected")
        self.assertEqual(
            replay(self.events), "kept\n\npartial streamed text, corrected"
        )

    def test_a_single_message_turn_is_unchanged(self):
        self.say("just the one")
        self.finish("just the one")
        self.assertEqual(replay(self.events), "just the one")

    def test_nothing_streamed_still_shows_the_final_text(self):
        self.finish("only at the end")
        self.assertEqual(replay(self.events), "only at the end")


class TheRealCodeMatches(unittest.TestCase):
    """The class above replays the logic; this pins the real source to it.

    A mirror test passes forever if the thing it mirrors changes underneath it,
    so the shape that caused the fault is asserted directly.
    """

    def setUp(self):
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        self.source = open(
            os.path.join(root, "crews_server.py"), encoding="utf-8"
        ).read()

    def test_a_fresh_message_no_longer_replaces_the_pane(self):
        block = self.source[
            self.source.index("def _emit_stream_text(piece):") :
        ][:900]
        self.assertIn('if _stream["fresh"]:', block)
        self.assertNotIn('"replace": True', block,
                         "a new message wipes the pane again")

    def test_a_fresh_message_separates_itself(self):
        block = self.source[
            self.source.index("def _emit_stream_text(piece):") :
        ][:900]
        self.assertIn('separator = "\\n\\n" if _stream["shown"] else ""', block)

    def test_the_final_correction_keeps_what_came_before(self):
        self.assertIn(
            '_stream["shown"][: _stream["start"]] + final_text', self.source
        )


class CodexMessagesStreamLive(unittest.TestCase):
    """stream_codex() must not hold a completed agent_message back until the
    process exits -- that swallowed 40+ seconds of real provider output behind
    a bare "Working..." timer (observed: assistant text at 6.5s, turn done at
    55.8s, nothing shown on the pane in between)."""

    def setUp(self):
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        if root not in sys.path:
            sys.path.insert(0, root)
        import crews_server as srv

        self.srv = srv
        self.events = []

        class FakeControl:
            def __init__(self):
                from threading import Event

                self.cancel = Event()
                self.session_id = "test"

            def set_process(self, process):
                pass

        class FakeProcess:
            def __init__(self, lines):
                self.stdout = lines
                self.returncode = 0

            def wait(self):
                pass

        self.control = FakeControl()
        self.session = {"id": "s1", "cwd": "/tmp"}

        lines = [
            json.dumps(
                {
                    "type": "item.completed",
                    "item": {"type": "agent_message", "id": "m1", "text": "first message"},
                }
            ),
            json.dumps(
                {
                    "type": "item.started",
                    "item": {"type": "command_execution", "id": "c1", "command": "echo hi"},
                }
            ),
            json.dumps(
                {
                    "type": "item.completed",
                    "item": {
                        "type": "command_execution",
                        "id": "c1",
                        "aggregated_output": "hi",
                    },
                }
            ),
            json.dumps(
                {
                    "type": "item.completed",
                    "item": {"type": "agent_message", "id": "m2", "text": "final message"},
                }
            ),
            json.dumps({"type": "turn.completed", "turn": {"status": "completed"}}),
        ]
        self.process = FakeProcess(lines)

        import contextlib

        self._patches = [
            unittest.mock.patch.object(srv, "run_process", return_value=self.process),
            unittest.mock.patch.object(srv, "codex_launch_cwd", return_value="/tmp"),
            unittest.mock.patch.object(srv, "auto_update_codex_before_turn", return_value={}),
            unittest.mock.patch.object(srv, "codex_thread_rollout_bytes", return_value=0),
            unittest.mock.patch.object(srv, "maybe_emit_unsafe_permissions_notice"),
            unittest.mock.patch.object(srv, "disabled_mcp_servers", return_value={}),
            unittest.mock.patch.object(srv, "safe_permissions_enabled", return_value=False),
            unittest.mock.patch.object(srv, "codex_sandbox_mode", return_value="workspace-write"),
            unittest.mock.patch.object(srv, "codex_live_usage_from_rollout_tail", return_value=None),
            unittest.mock.patch.object(srv, "emit_usage"),
            unittest.mock.patch.object(srv, "update_context"),
            unittest.mock.patch.object(srv, "update_codex_context_from_rollout"),
            unittest.mock.patch.object(
                srv, "codex_turn_usage_delta", return_value=({}, {})
            ),
            unittest.mock.patch.object(
                srv, "codex_thread_rollout_path", return_value=""
            ),
        ]
        self._stack = contextlib.ExitStack()
        for patch in self._patches:
            self._stack.enter_context(patch)
        self.addCleanup(self._stack.close)

    def emit(self, event):
        self.events.append(event)

    def test_the_first_message_streams_before_the_command_runs(self):
        self.srv.stream_codex(self.session, "prompt", "gpt-5.6-sol", self.emit, self.control)
        deltas = [e for e in self.events if e.get("type") == "delta"]
        commands = [
            e for e in self.events if e.get("kind") == "commandExecution"
        ]
        first_delta_index = self.events.index(deltas[0])
        command_index = self.events.index(commands[0])
        self.assertLess(first_delta_index, command_index)

    def test_the_final_message_streams_and_the_first_becomes_a_note(self):
        self.srv.stream_codex(self.session, "prompt", "gpt-5.6-sol", self.emit, self.control)
        deltas = [e for e in self.events if e.get("type") == "delta"]
        notes = [e for e in self.events if e.get("kind") == "note"]
        self.assertEqual(len(notes), 1)
        self.assertEqual(notes[0]["content"], "first message")
        streamed_texts = [d["text"] for d in deltas if not d.get("replace")]
        self.assertIn("first message", streamed_texts[0])
        self.assertTrue(any("final message" in text for text in streamed_texts))

    def test_the_turn_end_replace_holds_only_the_final_answer(self):
        self.srv.stream_codex(self.session, "prompt", "gpt-5.6-sol", self.emit, self.control)
        deltas = [e for e in self.events if e.get("type") == "delta"]
        replaces = [d for d in deltas if d.get("replace")]
        self.assertEqual(len(replaces), 1)
        self.assertEqual(replaces[0]["text"], "final message")


if __name__ == "__main__":
    unittest.main()
