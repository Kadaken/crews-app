"""Nothing the agent says is thrown away.

Reported: a question the owner was asked to answer disappeared from the chat
while the turn was still running. Cause: only the LAST text of a turn became an
agentMessage; every earlier one became a system item tagged "progress", and the
chat payload drops system items. A flush happens before every tool call, so
anything said before running another command never reached the conversation.
"""
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


def _transcript(lines):
    handle = tempfile.NamedTemporaryFile("w", suffix=".jsonl", delete=False)
    for line in lines:
        handle.write(json.dumps(line) + "\n")
    handle.close()
    return handle.name


def _assistant(text=None, tool=None, uuid_=""):
    block = (
        {"type": "text", "text": text}
        if text is not None
        else {"type": "tool_use", "name": "Bash", "input": {"command": "ls"}}
    )
    return {
        "type": "assistant",
        "uuid": uuid_ or f"u{abs(hash((text, tool)))}",
        "message": {"content": [block]},
    }


class AgentMessagesKept(unittest.TestCase):
    def _turn_texts(self, path):
        turns = srv.claude_jsonl_turns(path)
        self.assertTrue(turns, "no turns parsed")
        return [
            item.get("text")
            for item in turns[-1]["items"]
            if item.get("type") == "agentMessage"
        ]

    def test_a_question_asked_before_more_work_survives(self):
        # The exact reported shape: say something ending in a question, then
        # keep working, then say something else.
        path = _transcript([
            {"type": "user", "uuid": "p1",
             "message": {"content": [{"type": "text", "text": "go"}]}},
            _assistant(text="You: Push the website fix live now?", uuid_="a1"),
            _assistant(tool=True, uuid_="a2"),
            _assistant(text="Both agents are back.", uuid_="a3"),
        ])
        try:
            texts = self._turn_texts(path)
        finally:
            os.unlink(path)
        self.assertIn("You: Push the website fix live now?", texts)
        self.assertIn("Both agents are back.", texts)

    def test_order_is_preserved(self):
        path = _transcript([
            {"type": "user", "uuid": "p2",
             "message": {"content": [{"type": "text", "text": "go"}]}},
            _assistant(text="first", uuid_="b1"),
            _assistant(tool=True, uuid_="b2"),
            _assistant(text="second", uuid_="b3"),
            _assistant(tool=True, uuid_="b4"),
            _assistant(text="third", uuid_="b5"),
        ])
        try:
            texts = self._turn_texts(path)
        finally:
            os.unlink(path)
        self.assertEqual(texts, ["first", "second", "third"])

    def test_nothing_is_demoted_to_a_hidden_progress_item(self):
        path = _transcript([
            {"type": "user", "uuid": "p3",
             "message": {"content": [{"type": "text", "text": "go"}]}},
            _assistant(text="said out loud", uuid_="c1"),
            _assistant(tool=True, uuid_="c2"),
            _assistant(text="done", uuid_="c3"),
        ])
        try:
            turns = srv.claude_jsonl_turns(path)
        finally:
            os.unlink(path)
        hidden = [
            item for item in turns[-1]["items"]
            if item.get("tag") == "progress"
        ]
        self.assertEqual(hidden, [], "text was hidden from the conversation")


if __name__ == "__main__":
    unittest.main()
