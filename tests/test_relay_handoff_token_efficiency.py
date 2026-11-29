"""A relay Acquire Hand Off, watched live, cost 294,788 tokens for one
"Start 1" kickoff reply -- confirmed by reading the actual session's
messages back off the bridge. The Architect read a lean packet, THEN
opened the source's full verbatim transcript (a source at 96% of a
1,000,000-token context) because the packet's own "if this isn't enough"
fallback pointed straight at it.

Asked afterward: "is Crews doing it the best possible way? ... whats the
plan for how to make it token efficient." Two fixes, both scoped to a
RELAY target only (relay_role set to architect/builder) -- the ordinary
single-chat Handoff button keeps its old shape, since a human reads
whatever they open there and the file-based fallback chain is exactly
what they'd want to page through by hand:

1. Drop the verbatim-transcript fallback pointer entirely for a relay
   target -- the one item large enough to have caused the blowup.
2. Inline the packet directly into the kickoff context (asked: "would
   this handoff be best existing in a .md file? or as a message to
   send?" -- answer: both, message for the guaranteed first read, file
   kept only as a fallback for if it's forgotten later).
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


def _session(**overrides):
    base = {
        "id": "hv-test",
        "title": "Test Chat",
        "agent": "claude",
        "cwd": "/tmp",
        "context": {"used": 500, "limit": 1000},
        "turns": [
            {
                "status": "completed",
                "items": [
                    {
                        "type": "userMessage",
                        "content": [{"type": "text", "text": "keep going"}],
                    },
                    {"type": "agentMessage", "text": "Done for now."},
                ],
            }
        ],
    }
    base.update(overrides)
    return base


class AnEmptyTranscriptPathDropsOnlyThatFallback(unittest.TestCase):
    def test_the_fuller_packet_pointer_still_appears(self):
        packet = srv.structured_handoff_packet(
            _session(),
            minimal=True,
            handoff_artifact_path="/tmp/HANDOFF.md",
            transcript_path="",
        )
        self.assertIn("/tmp/HANDOFF.md", packet)

    def test_the_full_prior_conversation_pointer_does_not(self):
        # "Their last message, verbatim" is a different, wanted feature --
        # this checks the fallback pointer to the full raw transcript
        # specifically is gone, not the word "verbatim" anywhere at all.
        packet = srv.structured_handoff_packet(
            _session(),
            minimal=True,
            handoff_artifact_path="/tmp/HANDOFF.md",
            transcript_path="",
        )
        self.assertNotIn("full prior conversation", packet)
        self.assertNotIn("TRANSCRIPT.md", packet)


class TheDeployToExistingSourceOnlyDropsTheTranscriptForRelay(unittest.TestCase):
    """_deploy_handoff_to_existing_locked needs real session files on disk
    to run end to end -- checked at the source level instead, the same way
    the Dart source-shape tests verify wiring that needs a live bridge."""

    def setUp(self):
        with open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8") as fh:
            self.source = fh.read()
        start = self.source.index("def _deploy_handoff_to_existing_locked")
        end = self.source.index("\ndef ", start + 1)
        self.body = self.source[start:end]

    def test_relay_target_gets_no_transcript_path(self):
        self.assertIn(
            'transcript_path="" if is_relay_target else '
            'source.get("handoff_transcript_artifact")',
            self.body,
        )

    def test_relay_target_inlines_the_packet_into_the_kickoff_context(self):
        self.assertIn("if is_relay_target:", self.body)
        self.assertIn('f"{packet}"', self.body)

    def test_relay_target_still_writes_the_file_as_a_fallback(self):
        self.assertIn("save_private_record_text(target_artifact, packet)", self.body)
        self.assertIn("as a fallback", self.body)

    def test_the_ordinary_non_relay_handoff_keeps_the_old_path_only_shape(self):
        else_start = self.body.index("else:")
        else_body = self.body[else_start:]
        self.assertIn(
            "This handoff is being injected into an existing session. Read it before",
            else_body,
        )
        self.assertNotIn('f"{packet}"', else_body)


if __name__ == "__main__":
    unittest.main()
