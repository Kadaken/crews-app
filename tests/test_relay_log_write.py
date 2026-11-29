"""2026-09-11 handoff, "NEXT TASK": Crews writes a forwarded Relay reply's
full text to RELAY_LOG/ in the project root itself, mechanically, so the
RECEIVING side's turn stops paying full token cost every round for a
paragraph the SENDING side already wrote once. This is the write endpoint
the Dart forward path (_stageRelayForward / _autoForwardRelayReply) calls.

Confirmed design, his words: "if crews is going to orchestrate it... written
into the program automatically" -- code-driven, not reliant on any one
agent's behavior.
"""
import os
import shutil
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as server  # noqa: E402
import commands  # noqa: E402


class FakeHandler:
    def __init__(self):
        self.responses = []

    def _json(self, status, payload):
        self.responses.append((status, payload))

    @property
    def status(self):
        return self.responses[-1][0]

    @property
    def payload(self):
        return self.responses[-1][1]


class RelayLogWriteTests(unittest.TestCase):
    def setUp(self):
        self._dir = tempfile.mkdtemp()
        self.project = os.path.join(self._dir, "Example Project")
        os.makedirs(os.path.join(self.project, ".crews"))
        with open(
            os.path.join(self.project, ".crews", "project.json"),
            "w",
            encoding="utf-8",
        ) as fh:
            fh.write("{}")

    def tearDown(self):
        shutil.rmtree(self._dir, ignore_errors=True)

    def _write(self, **overrides):
        request = {
            "root": self.project,
            "number": 24,
            "from_role": "architect",
            "text": "Full detail the Builder needs.",
        }
        request.update(overrides)
        handler = FakeHandler()
        commands._relay_log_write(handler, None, request)
        return handler

    def test_writes_the_full_text_under_relay_log_in_the_project_root(self):
        handler = self._write()
        self.assertEqual(handler.status, 200)
        self.assertEqual(handler.payload["path"], "RELAY_LOG/24-architect-to-builder.md")
        written = os.path.join(self.project, "RELAY_LOG", "24-architect-to-builder.md")
        self.assertTrue(os.path.isfile(written))
        with open(written, encoding="utf-8") as fh:
            self.assertEqual(fh.read(), "Full detail the Builder needs.\n")

    def test_a_builder_reply_logs_the_opposite_direction_in_its_filename(self):
        handler = self._write(from_role="builder", number=5, text="Done.")
        self.assertEqual(handler.status, 200)
        self.assertEqual(handler.payload["path"], "RELAY_LOG/5-builder-to-architect.md")

    def test_the_relay_log_directory_is_created_on_first_write(self):
        self.assertFalse(os.path.isdir(os.path.join(self.project, "RELAY_LOG")))
        self._write()
        self.assertTrue(os.path.isdir(os.path.join(self.project, "RELAY_LOG")))

    def test_an_unregistered_root_is_refused(self):
        outside = tempfile.mkdtemp()
        try:
            handler = self._write(root=outside)
            self.assertEqual(handler.status, 400)
            self.assertFalse(os.path.isdir(os.path.join(outside, "RELAY_LOG")))
        finally:
            shutil.rmtree(outside, ignore_errors=True)

    def test_an_invalid_role_is_refused(self):
        handler = self._write(from_role="referee")
        self.assertEqual(handler.status, 400)

    def test_empty_text_is_refused(self):
        handler = self._write(text="   ")
        self.assertEqual(handler.status, 400)

    def test_a_path_outside_the_project_cannot_be_reached_through_the_number(self):
        # number is typed as an int and interpolated straight into the
        # filename -- confirm a non-int can't be smuggled through to widen
        # that into a path-escaping string.
        handler = self._write(number="../../etc/passwd")
        self.assertEqual(handler.status, 400)


if __name__ == "__main__":
    unittest.main()
