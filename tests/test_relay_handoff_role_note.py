"""Asked 2026-09-10, right after "no parking we need to get that hand off
thing working now" landed: "crews needs to be smart enough to draft TWO hand
offs from the conversation, right?"

Answer built here: one shared factual summary (structured_handoff_packet,
already deterministic and cheap -- no separate LLM draft per role, which
would cost more and risk the two disagreeing), framed differently per role
when it's staged into an existing Relay-paired chat via
deploy_handoff_to_existing. The role is read straight off the target
session's own relay_role, already persisted by the time a handoff is staged
into it.
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class RelayHandoffRoleNote(unittest.TestCase):
    def test_the_architect_is_told_to_plan_and_hand_off_the_first_piece(self):
        note = srv.relay_handoff_role_note("architect")
        self.assertIn("You are the Architect", note)
        self.assertIn("Start N", note)

    def test_the_builder_is_told_to_read_state_and_still_wait(self):
        note = srv.relay_handoff_role_note("builder")
        self.assertIn("You are the Builder", note)
        self.assertIn("wait for the Architect's first Start N", note)

    def test_the_two_notes_are_different(self):
        self.assertNotEqual(
            srv.relay_handoff_role_note("architect"),
            srv.relay_handoff_role_note("builder"),
        )

    def test_an_unpaired_target_gets_no_extra_note_at_all(self):
        for role in ("", "referee", None):
            self.assertEqual(srv.relay_handoff_role_note(role), "")

    def test_the_ordinary_injection_framing_is_untouched_by_the_role_note(self):
        # A regex elsewhere strips exactly this opening line back out of a
        # transcript's visible text -- the role note must never replace or
        # shorten it, only add to what follows.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn(
            '"This handoff is being injected into an existing session. '
            'Read it before "',
            source,
        )
        # 2026-09-10: relay_role is now computed once and reused (also
        # gating whether the transcript-fallback pointer is even built) --
        # the role note itself is unchanged, just no longer re-derived
        # inline at the call site.
        self.assertIn("relay_handoff_role_note(relay_role)", source)


if __name__ == "__main__":
    unittest.main()
