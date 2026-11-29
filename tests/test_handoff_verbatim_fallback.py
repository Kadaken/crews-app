"""Three fixes to the real handoff packet, researched and planned 2026-09-08
(`~/agent-docs/Chats/2026-09-08 - Crews options audit/Crews - handoff research
and rework plan.md`).

The literal last message was computed and thrown away; a richer HANDOFF.md
file was written and never pointed to; the full raw transcript was saved and
never referenced. All three are the same fix industry research on this exact
question agrees on: keep a cheap default, and keep a path back to the real
wording for when it is not enough.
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
                        "content": [
                            {"type": "text", "text": "the exact number was 47, not 45"}
                        ],
                    },
                    {"type": "agentMessage", "text": "Updated all references to 47."},
                ],
            }
        ],
    }
    base.update(overrides)
    return base


class TheLastMessageIsQuotedVerbatim(unittest.TestCase):
    def test_the_minimal_packet_includes_the_literal_text(self):
        packet = srv.structured_handoff_packet(_session(), minimal=True)
        self.assertIn("the exact number was 47, not 45", packet)

    def test_no_message_recorded_says_nothing_false(self):
        session = _session(turns=[])
        packet = srv.structured_handoff_packet(session, minimal=True)
        self.assertNotIn("verbatim:", packet)


class ItPointsToTheFilesThatAlreadyExist(unittest.TestCase):
    def test_both_paths_appear_when_given(self):
        packet = srv.structured_handoff_packet(
            _session(),
            minimal=True,
            handoff_artifact_path="/tmp/HANDOFF.md",
            transcript_path="/tmp/TRANSCRIPT.md",
        )
        self.assertIn("/tmp/HANDOFF.md", packet)
        self.assertIn("/tmp/TRANSCRIPT.md", packet)

    def test_neither_path_adds_a_section_when_absent(self):
        packet = srv.structured_handoff_packet(_session(), minimal=True)
        self.assertNotIn("If this isn't enough", packet)

    def test_full_packet_is_unaffected(self):
        # Only the lean, real-handoff packet gained these pointers -- the rich
        # one (already the fuller version) does not need to point at itself.
        packet = srv.structured_handoff_packet(_session(), minimal=False)
        self.assertNotIn("If this isn't enough", packet)


class TheVerbatimTranscriptIsWrittenAndCleanOfToolNoise(unittest.TestCase):
    def setUp(self):
        self.written = []
        self._real_save = srv.save_text_atomic
        srv.save_text_atomic = self._capture

    def tearDown(self):
        srv.save_text_atomic = self._real_save

    def _capture(self, path, content):
        self.written.append((path, content))

    def test_user_and_assistant_text_both_land_in_the_file(self):
        path = srv.write_verbatim_transcript(_session())
        self.assertTrue(path.endswith("TRANSCRIPT.md"))
        content = dict(self.written)[path]
        self.assertIn("the exact number was 47, not 45", content)
        self.assertIn("Updated all references to 47.", content)

    def test_it_says_it_is_not_curated(self):
        path = srv.write_verbatim_transcript(_session())
        content = dict(self.written)[path]
        self.assertIn("Not curated", content)

    def test_tool_call_items_are_not_duplicated_here(self):
        # That is the note-taker's territory to skip too, on purpose -- this
        # file exists for exact WORDING, not a second copy of tool output.
        session = _session()
        session["turns"][0]["items"].append(
            {"type": "commandExecution", "command": "npm test", "aggregatedOutput": "x" * 5000}
        )
        path = srv.write_verbatim_transcript(session)
        content = dict(self.written)[path]
        self.assertNotIn("npm test", content)
        self.assertNotIn("x" * 100, content)

    def test_an_empty_session_writes_nothing(self):
        path = srv.write_verbatim_transcript(_session(turns=[]))
        self.assertEqual(path, "")
        self.assertEqual(self.written, [])


class StageHandoffWritesBothFilesAndWiresThePacket(unittest.TestCase):
    def test_the_transcript_path_is_stamped_on_the_session(self):
        session = _session()
        srv.stage_handoff(session, force=True)
        self.assertTrue(session.get("handoff_transcript_artifact", "").endswith("TRANSCRIPT.md"))
        self.assertTrue(os.path.isfile(session["handoff_transcript_artifact"]))
        self.assertTrue(os.path.isfile(session["handoff_stage_artifact"]))


if __name__ == "__main__":
    unittest.main()
